# Análisis a fondo — 100 pasadas (2026-12-27, tanda 35)

Orden de Sebastián: «quiero que lo analices 100 veces o menos, pero hazlo a
fondo muy a fondo» + «busca errores y soluciónalos». Cinco frentes en
paralelo (IPA/CI, app Swift, puente/kits/seguridad, motor, runtime/
construcción), 20 pasadas cada uno, renumeradas 1–100. Cada pasada:
comprobación concreta con evidencia y veredicto. Los errores claros se
arreglaron en esta misma tanda (sección final); lo que exige su iPhone o
una decisión queda priorizado, sin fingir.

## Resumen ejecutivo

**¿Va a abrir?** Muy probablemente sí: la IPA #84 es un Mach-O arm64
válido, minos 26.0, sin símbolos sin resolver, y la capa Swift no tiene
crashes potenciales conocidos (1 force unwrap protegido en 6.970
líneas). Pero **no está probado**: nadie la ha abierto en el iPhone.

**¿Qué falta para jugar?** Todo el tramo final, en orden: (1) prueba en
LiveContainer; (2) sonda JIT/memoria — implementada en esta tanda, falta
su veredicto en el dispositivo; (3) arranque real del host: nadie llama
a `peanuts_host_main`, no hay ventana de juego presentada desde SwiftUI
ni hilo big-stack; el motor compila entero en la `.a` pero al binario
solo llega lo referenciado (186/490 fuentes, dead-strip); (4)
construcción en el iPhone: no hay packer dentro de la app (ni Python, ni
traductor de shaders C# NativeAOT probado en ios-arm64, ni perfiles);
los kits `.pnk` Rust sí están dentro y ahora se importan y verifican de
verdad. (5) Pausa en segundo plano.

**Riesgos ordenados:**
1. Arranque del host sin cablear — bloqueante, es la siguiente fase.
2. Reserva guest >6 GiB en 56 perfiles (FC 27: 7,0 GiB) — **arreglado**
   en esta tanda recortando el alias a 5,5 GiB en iOS; falta probarlo.
3. JIT de LiveContainer/SideInstaller sin comprobar — sonda implementada,
   veredicto pendiente en el dispositivo.
4. Traductor de shaders C# NativeAOT ios-arm64 sin probar — incógnita
   nº 1 de la construcción en dispositivo.
5. Memoria física ~6 GB compartida con LiveContainer; pool guest
   3.285 MiB + host/Metal: margen estrecho, ahora medible con la sonda.
6. OP_WAIT_EVENT/SYNC descartados en el shim gráfico: corrupción visual
   posible en juegos que los emitan; arreglo diseñado, no aplicado
   (exige partir la sumisión o portar la cola nq_*).
7. Sparse/shadow sin aliasing: rangos desalineados escritos por GPU no
   resuelven a físico (limitación declarada tanda 32).
8. Sin pausa en segundo plano: salir a Home en partida = kill probable.

**Arreglado en esta tanda** (detalle al final): arrastre táctil roto,
herencia destruida en menú rápido, entornoExtra ignorado, interruptores
developer inalcanzables por juego, kits que solo guardaban el nombre
(ahora copia+verificación+confianza cargada), persistencia que podía
perder todo el estado, sala Local fantasma, Online mal descrito,
versión [v65536] no detectada, puente que se contradecía, env por
ámbito, log con desborde latente, sonda JIT/memoria, stats gráficas
neutras con comentario falso, traductor exec sin tope de saltos, QoS,
caché dm_pad_letters por TU, doble DMSH_CHAIN, reserva guest >6 GiB,
icono ausente, licencias ausentes, CI que enmascaraba fallos, y más.

## Pasadas 1–20 · IPA/binario y CI/repo

1. **Inventario IPA — OK.** 7 entradas, 5 ficheros: binario
   16.892.216 B, Info.plist, PkgInfo, catalogo.json,
   interruptores.json. Sin Frameworks ni firma. Estructura Payload
   correcta para LiveContainer.
2. **Info.plist — HALLAZGO menor.** 34 claves coherentes; faltaban
   iconos, localización es, document types .pnk; versión 0.1.0 ≠
   0.2.3. Arreglado: 0.2.3 + es (pasada 14 del frente Swift).
3. **Firma/entitlements — HALLAZGO documental.** 0 LC_CODE_SIGNATURE;
   increased-memory-limit declarado en project.yml no viaja en la IPA
   sin firmar: en LiveContainer manda la firma del anfitrión.
4. **Icono/launch — HALLAZGO, arreglado.** Sin AppIcon salía genérico;
   creado Assets.xcassets con PNG 1024 (cacahuete sobre crema) y
   ASSETCATALOG_COMPILER_APPICON_NAME "AppIcon".
5. **Arquitectura — OK.** arm64 non-fat, platform iOS, sdk 26.5,
   minos 26.0, PIE, 52 dylibs todos del sistema.
6. **Símbolos pnk_* — OK.** 11/11 presentes como T globales en el
   binario; el dlsym de KitsPnk los encontrará (no hacía falta
   export_dynamic). pnk_version devuelve 0.1.0.
7. **Puente y kits alcanzables — HALLAZGO, arreglado en parte.** Solo
   4/9 pn_motor_* en el binario (los que llama la UI); KitsPnk tenía
   cero llamantes y root_keys.toml no iba en la IPA: todo kit tier 2.
   Ahora la UI importa/verifica y la confianza se carga al arrancar.
8. **Dead-strip del motor — HALLAZGO principal.** Solo 186/490 fuentes
   aportan código al binario; peanuts_host_main ausente. «Motor entero
   enlazado» era falso para el binario: comentario corregido. Al
   cablear el arranque entrará el resto (y puede destapar indefinidos/
   duplicados hoy escondidos).
9. **Recursos — OK con huecos, arreglados.** catalogo (282) e
   interruptores (662) byte a byte los del repo; faltaban licencias y
   root_keys: añadidos como recursos del bundle.
10. **Tamaño/símbolos — HALLAZGO.** Binario sin strip: LINKEDIT 38,8 %,
    124.914 símbolos, rutas del runner dentro. Útil para simbolizar;
    decisión de strip pendiente (ahorro ~6,4 MB sin comprimir).
    __bss 48 MB virtuales, no residentes hasta tocarlas.
11. **Manifiesto — OK.** 3.561 filas sin duplicados, hashes exactos
    contra engine/, ci-repo con exactamente los propios.
12. **Reproducibilidad — HALLAZGO parcial.** Upstream fijado por SHA,
    cargo --locked, vendor offline. Sin fijar: actions por tag,
    xcodegen sin versión, Xcode del runner sin registrar — ahora el
    workflow registra versiones en build.log.
13. **Licencias — HALLAZGO, arreglado.** GPL-3.0-or-later (no «GPL-3.0»),
    LICENSE-MIT-nxnative y NOTICE copiados a ci-repo y al bundle.
14. **.gitignore — OK con huecos, arreglados.** Añadidos linkmap.txt,
    ios/*.xcodeproj/, .DS_Store.
15. **Workflow triggers/permisos — OK, mejorado.** contents:read;
    añadidos concurrency cancel-in-progress y timeout 90.
16. **CI que enmascaraba fallos — HALLAZGO, arreglado.** host_msl
    || true fuera con assert condicional; pipefail + conteo exacto 11
    pnk; asserts Mach-O reales (arm64, minos, pnk, sin firma).
17. **Artefactos — OK, mejorado.** retention 30 días, rm -rf Payload,
    sha256 del IPA al log.
18. **Proyecto generado — OK.** project.yml generado y --check en CI;
    -force_load solo kits (origen de la pasada 8).
19. **Permisos vs código — OK.** Bluetooth/Bonjour _http._tcp/fotos
    add-only casan con el código que los pide; sin cámara/micrófono.
20. **Contenido/seguridad — OK.** Sin secretos, juegos ni claves en
    repo ni IPA; NOUNDEFS, indefinidos solo de sistema.

## Pasadas 21–40 · App Swift vs original Android

21. **Setup — HALLAZGO.** Real y persiste, pero el original es
    bienvenida + 5 pasos (el 5º: buscar kits) y carpeta de juegos no
    saltable; aquí 4 pasos todo saltable, sin validar claves/firmware.
    Adaptación declarada pendiente de fidelidad completa.
22. **Escaneo — OK con menores, uno arreglado.** Recursivo, formatos,
    fusión base/update/DLC, carátulas reales. Regex de versión no
    detectaba [v65536]: arreglado. .nup marca Listo sin base; carátulas
    en memoria sin límite total.
23. **Biblioteca 5 vistas — OK con sección muerta.** Vistas/filtros/
    orden/búsqueda reales; tiempoJugado nunca se escribe: «Continuar»
    nunca aparece y dos órdenes son inertes sin decirlo.
24. **Página de juego 12 áreas — OK, arreglos.** Orden fiel; subtítulo
    Mods contaba lista legada: arreglado. Despacho por título en
    español frágil; companion acepta cualquier archivo.
25. **Ajustes 10 secciones + búsqueda — HALLAZGO, arreglado en parte.**
    Índice de búsqueda apuntaba a filas inexistentes: limpiado. Tocar
    resultado solo cambia de sección. Toggles mudos: ver pasada 38.
26. **Interruptores 662 — HALLAZGO grave, arreglado el alcance.** JSON
    exacto; por defecto se ven 18/662 y los 581 developer eran
    inalcanzables por juego: ahora la página pasa mostrarDesarrollador.
    Sin validación por tipo; búsqueda no busca en significado (inglés).
27. **Editor táctil — HALLAZGO grave, arreglado.** DragGesture sin
    coordinateSpace: el botón saltaba a la esquina. Faltaban L3/R3:
    añadidos (17 elementos). .pnc incompatible con el zip v2 original
    y la UI afirmaba lo contrario: texto veraz ahora; formato
    original pendiente.
28. **Usuarios/Mii — OK, arreglos.** CRUD real; color de usuario no
    pintaba: arreglado. Vista previa Mii ignora media ficha (declarado
    que no es render firmware).
29. **amiibo — OK, arreglos.** Tap sin juego no hacía nada y borrar
    dejaba la foto huérfana: arreglado. Doble interruptor global/juego
    sin lógica combinada.
30. **Partidas — HALLAZGO, arreglado.** Picker leía usuario resuelto:
    «El global» nunca salía seleccionado. Importar no comprobaba
    bookmark. Carpeta propia es toggle sin selector.
31. **Mods/trucos — OK.** Real y persistido, aplicar es del motor
    (declarado). Reimportar trucos no actualiza; export incluye
    desactivados.
32. **Companion/menús/overlay — HALLAZGO, arreglado.** Menú rápido
    destruía la herencia con valores duros: ahora fallback global.
    Niveles de overlay no cambian nada salvo Apagado; varios ajustes
    guardados sin efecto ni en la vista previa.
33. **Local/Online — HALLAZGO, arreglado el texto.** Sala preparada
    persistía días: ya no persiste. «Online apagado como en Android»
    era falso (Nextendo funciona en Android): texto veraz en 4 sitios.
34. **Temas 12+personalizado — HALLAZGO de cobertura.** Reales en
    setup/biblioteca/juego/editor; pantallas Form usan colores del
    sistema: media app clara con tema oscuro. Sin declarar.
35. **Catálogo 282 — OK.** Exacto contra upstream, en Acerca de ›
    Juegos. Si el JSON no decodifica, «Juegos (0)» en silencio.
36. **Persistencia — HALLAZGO grave, arreglado.** Tipos anidados sin
    tolerancia: un campo nuevo futuro = estado entero perdido en
    silencio y sobrescrito. Ahora decodeIfPresent en 10 tipos, .roto
    conservado, .bak al escribir, flush en segundo plano.
37. **Crashes — OK.** 1 force unwrap protegido, sin try!/as!/
    fatalError, bindings por id. Riesgos menores documentados.
38. **Botones/ajustes muertos — HALLAZGO transversal.** ~25 toggles
    guardados y jamás leídos sin decirlo (pantallaInicio, rotación,
    avisos, vistaDesarrollador…). Pendiente: cablear o declarar.
39. **Inglés sin traducir — HALLAZGO concentrado.** UI propia en
    español; 644 interruptores muestran DM_* y significado en inglés.
    Decimales con punto: arreglados a es_ES.
40. **Puente/kits desde UI — HALLAZGO, arreglado.** entornoExtra nunca
    llegaba al env.txt: fusionado al final en todos los sitios por
    juego. Kits solo guardaban el nombre: ahora copia+verifica.
    aplicarEnv/parar/registro sin llamantes (registro ya se comparte).

## Pasadas 41–60 · Puente, kits .pnk, seguridad

41. **Qué llama la UI — HALLAZGO.** Solo construir/lanzar/estadoTexto/
    versionOriginal; aplicarEnv/parar/registro/enlazado sin llamantes
    (registro y enlazado ya vivos tras los arreglos).
42. **Rechazos del puente — OK veraz.** Mensajes en español, nada finge
    éxito. Código NO_ENLAZADO mentía: nuevo SIN_ARRANQUE.
43. **Arranque host — HALLAZGO bloqueante.** peanuts_host_main nadie lo
    llama; Swift pasa directorio_pack=nil siempre.
44. **Estado contradictorio — HALLAZGO, arreglado.** estado() decía
    NO_ENLAZADO y el texto «enlazado»: nuevo estado
    ENLAZADO_SIN_ARRANQUE, enlazado=true, cabecera actualizada.
45. **env.txt muere en el puente — HALLAZGO, arreglado en parte.**
    g_env escritura muerta, global y juego se pisaban, lanzar guardaba
    antes de validar: ahora env por ámbito y validación primero.
    Sigue sin llegar al núcleo hasta cablear el host (declarado).
46. **Generación env.txt — OK.** Ordenado, Auto no se escribe, juego
    gana sobre global, formato del original.
47. **Log del motor — HALLAZGO, arreglado.** Buffer 8 KB, lanzar/parar
    no registraban, desborde latente si línea >8 KB, compartir registro
    no lo incluía: todo corregido.
48. **Kits dlsym — OK (corrección).** Los 11 pnk_* son T globales en el
    binario (pasada 6): dlsym los encontrará. No era el problema.
49. **Importar kit — HALLAZGO, arreglado.** Solo guardaba el nombre,
    sin copiar ni verificar, llamándolo «firmado»: ahora copia a
    ApplicationSupport/kits/, verifica y muestra tier/missing.
50. **Confianza — HALLAZGO, arreglado.** fijarConfianza sin llamar y
    root_keys fuera del bundle: todo tier 2. Ahora recurso en bundle y
    carga al arrancar. Delegaciones/revocaciones: con el feed.
51. **FEATURES/rechazo Vulkan — OK con pero.** gfx.metal/companion.panel
    dentro; vulkan/turnip/lsfg/segunda pantalla en missing y rechazo
    aunque se acepte. Errores FFI en inglés: mapear en UI pendiente.
52. **Reglas de instalación — OK.** Tier 2 exige opt-in, kit solo
    datos, FFI con nulos/pánico/JSON liberado correctos.
53. **Feed — HALLAZGO declarado.** Sin UI ni descarga; verificador Rust
    existe. 0% superficie, coherente con nada-sin-permiso.
54. **Puente KitsPnk — OK.** Firmas coinciden con la cabecera; el
    problema era nadie lo llama (ya no) y sin confianza (ya no).
55. **Red en Swift — OK.** Cero URLSession/NWConnection/WebView: la
    capa Swift no puede descargar ni queriendo.
56. **Red en el motor — OK hoy, vigilar.** SSL/web/LAN enlazados pero
    inalcanzables sin arranque; al cablear el host, re-auditar.
57. **Claves/juegos nunca salen — OK.** Solo bookmarks en UserDefaults,
    Swift no los lee ni copia, sin ruta de subida.
58. **Logs/compartir — OK con nota.** Sin print/NSLog; ShareLink siempre
    del usuario, sin rutas absolutas ni claves.
59. **Permisos Info.plist — OK.** Bluetooth/red local/fotos-add
    justificados y en español; saltarán cuando el motor los pida.
60. **Exposición contenedor — HALLAZGO menor.** FileSharing expone
    Documents; hoy nada sensible ahí, pero packs/saves/logs futuros
    quedarán visibles en Archivos. Decisión pendiente.

## Pasadas 61–80 · Motor enlazado

61. **Stubs weak adaptador — HALLAZGO.** 32 weak sin definición fuerte
    rival: viven todos. front_ios_boot no-op bloquea arranque;
    Joy-Con desdoblado/web/menú/multiusuario/oe-save/SSL guest muertos.
62. **Stubs fuertes tanda 32 — OK con notas.** publish_gpu atómico real,
    prewarm_upload no-op deliberado (sube a terceros), GL sync real,
    vsync fijo 60: 120 fps no cableado.
63. **Weak en el resto — OK + 1 HALLAZGO.** ~149 weak, las fuertes ganan
    donde existen (verificado en binario). Tablas pnamiibo/pnforce con
    símbolos ELF __start/__stop: en Mach-O nadie las lee, registros
    amiibo/online se pierden en silencio. Arreglo: plat_table().
64. **Declaraciones mtl_* del shim — OK.** 46 débiles con null-check,
    layouts con static asserts. hueco() avisaba una vez global:
    arreglado, ahora por tipo.
65. **OP_WAIT_EVENT/SYNC descartados — HALLAZGO grave, no aplicado.**
    Trabajo posterior al WAIT se ejecuta sin esperar: corrupción
    visual/carrera. Arreglo: partir sumisión y esperar en CPU, o
    portar cola nq_*. No renumerar.
66. **exec_rest/sub_index no-op — HALLAZGO rendimiento.** Lookaheads
    truncados; optimizaciones perdidas, no corrección.
67. **mdi_n/stride + DrawTexture — OK + bug estrecho.** Multi-draw ya
    expandido por el recorder. Bug: doble base en DrawTexture con
    segundo pool (recorder suma, bound_handle vuelve a sumar).
    copy_stride persiste entre command buffers.
68. **tex_write_region — HALLAZGO rendimiento.** Correcto pero re-subida
    completa por texel; vía directa mtl_tex_write_subregion sin usar.
69. **Stats neutras — HALLAZGO, arreglado.** Comentario «sin equivalente»
    falso en 5 de 7: ahora delega a mtl_* reales con null-check.
70. **Sparse/shadow — HALLAZGO conocido declarado.** Sin aliasing;
    rangos desalineados GPU no resuelven. vpool_reserve hasta 64 GB
    puede fallar en LiveContainer. Completo = portar vpool_map.
71. **Dirty 4K/16K — OK.** Redondeo a página host con protección de
    hermanas; falsos dirty de vecinos, no corrección.
72. **nvn_gl_tex_desc=0 — HALLAZGO.** Textura GL→NVN queda vacía/negra;
    vía real mtl_tex_init_gl compilada pero nadie la llama.
73. **MetalFX SDK 27 vs 26 — OK.** Guardas de compilación + @available,
    fallback declarado en iOS 26, sin weak-imports.
74. **QoS plat — HALLAZGO menor, arreglado.** «Sin equivalente público»
    era falso: pthread_override_qos_class_* implementado.
75. **JIT/W^X plat — HALLAZGO de diseño, sonda añadida.** Sin MAP_JIT ni
    entitlement: depende de LiveContainer/SideInstaller; sin sonda el
    primer mprotect mataba sin mensaje. Sonda en el puente ahora.
    plat_sem_destroy fugaba: arreglado con dispatch_release.
76. **Forwarders-unión — OK + 1 HALLAZGO, arreglado.** 8 forwarders
    coherentes; dm_pad_letters caché por TU: movida a TU única.
    Riesgo estructural ABI si la unión añade campos a struct compartido.
77. **Duplicados — OK hoy.** Enlace verde; objetos no tirados pueden
    esconder duplicados fuertes al cablear arranque (error de enlace,
    no corrupción silenciosa).
78. **dm_* sin definición escondidos — HALLAZGO.** main.o fuera: sus
    referencias nunca se resolvieron. Weak sin definición (vka_env_*,
    nxhost_*, pn_host_*…) tras null-check según patrón; verificar una
    a una antes de tirar esos objetos.
79. **Otros huecos gpb — HALLAZGO menor.** event_cpu_signal solo aviso,
    queue_wait_fence serializa colas (riesgo deadlock), present sin
    HDR, tex_flushed descarta retorno, pool place sin colocación.
80. **Traductor exec — HALLAZGO, arreglado en parte.** OP_JUMP sin límite
    = bucle infinito y BIND_TEX1 sin clamp: tope 1M y clamp 0xfffff
    ahora. Record corrupto aborta la traducción entera; alloc por submit.

## Pasadas 81–100 · Runtime, construcción, plan

81. **Motor en binario, nadie lo llama — HALLAZGO bloqueante.** Secciones
    swhle/swnvn/swforce presentes; peanuts_host_main/front_run/
    load_modules dead-stripped.
82. **JIT/W^X sin sonda — HALLAZGO, sonda implementada.** Loader sella
    RW→RX con mprotect sin pedir nada; sonda RW→RX+ejecución con
    sigsetjmp en el puente, veredicto en español, sin matar el proceso.
83. **Alias escribible vm_remap — OK con incógnita.** Alias RW existe en
    iOS; si LiveContainer lo permite sin entitlement JIT propio lo dice
    la sonda (también lo prueba).
84. **Reserva guest >6 GiB — HALLAZGO bloqueante, arreglado.** 56/282
    perfiles >6 GiB, FC 27 7,0 GiB: die() al arrancar sin
    extended-virtual-addressing. Recorte de alias a 5,5 GiB en iOS
    manteniendo heap/stack, suelo 256 MB, log al recortar; etiqueta de
    log GL_IOS_TRIM corregida en hle_svc.c.
85. **Memoria física — HALLAZGO de medición, sonda lo expone.** Pool
    3.285 MiB + host/Metal sobre ~6 GB compartidos; os_proc_available_
    memory y phys_footprint ahora en la sonda.
86. **increased-memory-limit — HALLAZGO de concepto.** Declarado, ausente
    en IPA sin firmar, y en LiveContainer manda el anfitrión (GetMoreRam
    sobre su App ID; SideStore no lo añade). Falta también
    extended-virtual-addressing para cuando el anfitrión lo conceda.
87. **Thermal — OK.** thermalState sin °C/W inventados. Sin política de
    bajar resolución/fps en .serious: paridad pendiente.
88. **Segundo plano — HALLAZGO.** Sin scenePhase ni pausa de guest: iOS
    mata apps con GPU en background. Solución pausar, no background modes.
89. **120 Hz — HALLAZGO menor.** Base lista (CADisableMinimumFrameDuration,
    CAFrameRateRange, maximumFramesPerSecond); adaptador vsync fijo 60 y
    ajuste Swift sin aplicar.
90. **Packer en proceso — HALLAZGO bloqueante para construir.** IPA sin
    Python/tools/packer/perfiles: construir en el iPhone hoy imposible.
91. **Kits Rust — OK.** Única pieza de construcción realmente dentro,
    compilada aarch64-apple-ios, FEATURES correctas, trust presente.
92. **Importador C sin llamante — HALLAZGO.** 9 fuentes import/ en el
    target, nadie las llama; keys/firmware solo bookmarks sin validar.
93. **Rewriter --target apple — OK upstream, falta empaquetar.** Existe,
    loader rechaza target contrario con mensaje claro; forma Apple casa
    con plat_apple.
94. **Traductor C# NativeAOT ios-arm64 — HALLAZGO, incógnita nº 1.** Solo
    proyecto linux-bionic-arm64; sin proyecto iOS ni CI .NET. Se resuelve
    probándolo en CI macOS como experimento aislado.
95. **Cadena shaders Metal — HALLAZGO, DMSH arreglado.** dmsh_build con
    xcrun imposible en iPhone; vía MSL runtime. Dos DMSH_CHAIN
    (backend a0c0ae340c91 vs host 077302b21a05): ahora una sola, la del
    backend, el lado peanuts incluye la misma.
96. **MSL en runtime — OK.** newLibraryWithSource ya en el motor; host va
    en modo fuentes. Coste primer arranque a medir.
97. **Reuse/cola builds — HALLAZGO.** Sin reuse ni cola ni reanudación:
    rebuild completo 5–40 min y una interrupción tira el trabajo.
98. **Arranque front — HALLAZGO bloqueante.** front_ios_root nadie lo
    llama; falta equivalente a main.m de nxnative (env DM_*, log,
    preload, hilo big-stack, root VC desde SwiftUI).
99. **Perfiles runtime — HALLAZGO.** Mecanismo compila, dato nunca llega:
    DM_PROFILE_PATH sin fijar, profile.bin sin generar (compilador en
    Rust kits). FC 27 sin shader_map.tsv: tablas vienen del kit.
100. **CI/IPA — OK con detalles, arreglados.** macos-26, minos 26.0;
    host_msl || true tapaba fallos, binario sin strip, __bss 48 MB:
    asserts y registro de versiones ahora en el workflow.

## Arreglos aplicados en esta tanda (sin subir aún)

Swift (15 archivos): ControlesTactiles, ModelosSuperficie, Modelos,
EnJuego, Interruptores, Vistas, PaginaJuego, Local, PartidasMods,
PeanutsIOSApp, Escaneo, Amiibo, UsuariosMii, AjustesGlobales,
Info.plist. Puente/motor (9): engine/puente/PeanutsMotor.h/.c,
ios/PeanutsIOS/PuenteMotor.swift, engine/apple/gpb/gpb_metal_shim.c,
engine/apple/plat/plat_apple.c, engine/apple/host/dm_input.h,
engine/apple/front/front_adaptador.m, engine/peanuts/host/guest_layout.h
(pasa a propio), engine/peanuts/gfx/nvn/dmsh_chain.h (pasa a propio),
más engine/peanuts/host/hle_svc.c (etiqueta log, pasa a propio).
CI/tools: .github/workflows/ios.yml, tools/generar_proyecto_motor.py,
tools/preparar_ci_repo.py, tools/generar_icono.py (nuevo),
ios/project.yml regenerado. Creados: Assets.xcassets/AppIcon 1024,
ios/PeanutsIOS/root_keys.toml, LICENSE, NOTICE, LICENSE-MIT-nxnative.
Manifiesto regenerado: 3.561 archivos, 79 propios, --check OK.

## Sin arreglar, priorizado (exige iPhone o decisión)

1. Prueba IPA en LiveContainer y veredicto sonda JIT/memoria (su iPhone).
2. Arranque host completo (env, root VC, hilo big-stack) — siguiente fase.
3. NativeAOT C# ios-arm64 en CI como experimento aislado.
4. Packer en dispositivo (CPython embebido, patch_nso, reuse, cola).
5. OP_WAIT partir sumisión o portar cola nq_*; DrawTexture doble base;
   exec_rest; tex_write_region directo; GL tex vía mtl_tex_init_gl;
   tablas pnamiibo/pnforce con plat_table.
6. Pausa en segundo plano; política thermal; vsync 120 cableado.
7. Toggles mudos: cablear o declarar; temas en Forms; setup fiel 5
   pasos; .pnc zip v2; feed de kits; strip del binario (decisión);
   Documents expuesto (decisión).

## Plan siguiente fase, ordenado por riesgo

1. Probar IPA en LiveContainer tal cual (setup/biblioteca/escaneo).
2. Veredicto sonda JIT/memoria en el dispositivo.
3. Arranque host con pack hecho fuera, primer frame + log exportable.
4. Pausa segundo plano y parada limpia.
5. NativeAOT ios-arm64 experimento en CI.
6. CPython embebido + patch_nso en proceso, juego pequeño.
7. Cadena shaders en dispositivo (MSL runtime, cadena única ya fijada).
8. pack_ios + reuse + cola reanudable + kit fijado + importador real.
9. Primer juego de verdad y luego FC 27 midiendo memoria/thermal.
