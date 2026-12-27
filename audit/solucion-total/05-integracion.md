# Frente 5/5 — Integración y verificación: que «solucionar todo» sea comprobable

Fecha: 2026-12-27. Base: `audit/analisis-100-pasadas.md` completo (tanda 35)
+ inspección directa del árbol en el momento de escribir. Reglas cumplidas:
solo archivos nuevos (este y `05-protocolo-prueba.md`); `ci-repo/` no se ha
regenerado, ningún archivo existente se ha tocado, nada se ha subido.
Los frentes 1–4 trabajan en paralelo: donde su entrega aún no existe dejo
**[HUECO F1–F4]** marcado, sin inventar nombres de archivo ni resultados.

## Veredicto en una línea

«Solucionado» hoy solo puede significar tres cosas verificables por
separado: **(a)** código de la tanda 35 presente y coherente en el árbol,
**(b)** CI verde con asserts que no enmascaren, **(c)** veredicto en el
iPhone de Sebastián. (a) está; (b) está en curso con la subida de la
tanda 35; (c) no existe todavía — y hay un bloqueante nuevo que lo impide
parcialmente: **la sonda JIT/memoria no tiene botón en la UI** (§2). Todo
lo demás de este informe es el inventario para que ningún pendiente se
pierda entre tandas.

---

## 1. Inventario maestro de pendientes

Clasificación: **T35** = hecho en tanda 35 (en el árbol; falta CI verde
y/o dispositivo para darlo por probado) · **F1–F4** = en curso / siguiente
fase de código (frentes 1–4 o tandas siguientes; el dueño exacto se rellena
al integrar, ver §4) · **DISP** = solo se resuelve en el iPhone de
Sebastián · **DEC** = decisión de Sebastián (o ya tomada por el padre).
Las referencias son las pasadas del informe de 100.

### 1.1 Hecho en tanda 35 — presente en el árbol, NO probado en CI ni en dispositivo

| # | Qué | Pasadas | Evidencia / nota |
|---|---|---|---|
| T1 | Sonda JIT/memoria en el puente (mmap RW → `ret` → mprotect RX → ejecutar con sigsetjmp; alias vm_remap RW; `os_proc_available_memory` + phys_footprint) | 75, 82, 83, 85 | `engine/puente/PeanutsMotor.c:234`, cabecera `PeanutsMotor.h:102-117`, Swift `PuenteMotor.swift:46`. **Pero sin llamante en UI: ver §2, bloqueante I-0.** |
| T2 | Reserva guest >6 GiB recortada: alias a 5,5 GiB en iOS, heap/stack intactos, suelo 256 MB, log al recortar | 84 | `engine/peanuts/host/guest_layout.h:10,35-48`; etiqueta `GL_IOS_TRIM` en `hle_svc.c`. Sin probar con un perfil real (FC 27: 7,0 GiB). |
| T3 | Kits `.pnk` reales: copia a Application Support/kits + verificación + tier/missing en español; confianza cargada al arrancar desde `root_keys.toml` del bundle | 7, 40, 49, 50 | `ios/PeanutsIOS/Vistas.swift:896-941`, `PeanutsIOSApp.swift:57-63`, recurso en `ios/project.yml:892-893`. Delegaciones/revocaciones siguen sin feed (F-14). |
| T4 | Puente veraz: estado `ENLAZADO_SIN_ARRANQUE`, código `SIN_ARRANQUE`, env por ámbito sin pisarse, validación antes de guardar, log sin desborde y compartido | 42, 44, 45, 47 | `PeanutsMotor.c:120-201`, `PuenteMotor.swift:27-34`. El env sigue sin llegar al núcleo (F-1). |
| T5 | Persistencia tolerante: `decodeIfPresent` en 10 tipos, `.roto` conservado, `.bak` al escribir, flush en segundo plano | 36 | `Modelos.swift:381-385`, `PeanutsIOSApp.swift:32-40` (scenePhase → `guardarEstadoAhora`). |
| T6 | UI Swift: arrastre táctil + L3/R3 (17 elementos), herencia menú rápido, `entornoExtra` fusionado, interruptores developer alcanzables por juego, sala Local no persistente, texto Online veraz, `[v65536]` detectado, decimales es_ES, color usuario, foto amiibo huérfana, picker partidas, subtítulo Mods, índice de búsqueda limpio | 22, 24–27, 28–30, 32, 33, 39, 40 | Detalle por archivo en el informe, «Arreglos aplicados». |
| T7 | Icono AppIcon 1024, versión 0.2.3, localización es, licencias GPL-3.0-or-later + MIT nxnative + NOTICE en repo y bundle, `root_keys.toml` en bundle | 2, 4, 9, 13 | `Info.plist` (0.2.3, `es`), `ios/project.yml:886-893`. Document types `.pnk` siguen sin declarar (F-15). |
| T8 | CI que no enmascara: fuera `host_msl \|\| true` con assert condicional, pipefail, conteo exacto 11 `pnk_*`, asserts Mach-O (arm64, minos 26.0, sin firma), versiones registradas, concurrency + timeout 90, retention 30, sha256 al log | 12, 15–17, 100 | `.github/workflows/ios.yml:8,14,20,71-92,140-177`. Falta fijar actions/xcodegen/Xcode por versión (F-16). |
| T9 | Motor: stats gráficas delegando a `mtl_*` reales, `hueco()` por tipo, QoS `pthread_override_qos_class_*`, `plat_sem_destroy` sin fuga, caché `dm_pad_letters` en TU única, una sola cadena DMSH (la del backend), traductor exec con tope 1M y clamp, comentario dead-strip veraz | 8, 64, 69, 74–76, 80, 95 | Archivos listados en el informe («Puente/motor (9)»). |
| T10 | Manifiesto regenerado 3.561 archivos / 79 propios, `--check` OK; `.gitignore` completado | 11, 14 | Informe pasadas 11/14. Al integrar F1–F4 hay que regenerarlo (§4). |

**Regla de cierre de T1–T10:** ninguno se da por «solucionado» hasta que
(1) el CI de la tanda 35 salga verde con los asserts de T8 y (2) lo que
toque UI/sonda/memoria tenga veredicto DISP. Código presente ≠ probado.

### 1.2 En curso / siguiente fase de código (frentes 1–4 y tandas siguientes)

Ordenados por riesgo, como el plan del informe. **[HUECO F1–F4]** = el
frente dueño y su archivo de entrega se rellenan al integrar; no presupongo
qué frente hace qué.

| # | Pendiente | Pasadas | Bloquea a |
|---|---|---|---|
| F-0 | **Botón de la sonda en la UI** (Ayuda → «Sonda JIT y memoria») + incluir su línea en «Compartir registro» siempre, no solo si se ejecutó antes. Sin esto D-2 es imposible. Detalle §2/§4. | 82 (nuevo) | D-2 |
| F-1 | Arranque real del host: llamar a `peanuts_host_main`/`front_ios_root`, root VC desde SwiftUI, hilo big-stack, env DM_* + `directorio_pack` reales (hoy Swift pasa `nil` siempre), log exportable. Al tirar de esos objetos entrará el resto del motor (hoy 186/490 fuentes en el binario) y pueden salir duplicados/`dm_*` sin definición hoy escondidos: verificar uno a uno los weak sin definición (`vka_env_*`, `nxhost_*`, `pn_host_*`…). | 8, 43, 45, 61, 77, 78, 81, 98 | Jugar; F-2, F-5, F-9 |
| F-2 | Pausa en segundo plano (scenePhase → pausar guest; no background modes) y parada limpia (`parar`/`aplicarEnv` hoy sin llamante en UI). | 41, 88 | Sesión real |
| F-3 | Experimento NativeAOT C# ios-arm64 en CI macOS aislado (hoy solo proyecto linux-bionic-arm64; sin proyecto iOS ni CI .NET). Incógnita nº 1 de construir en el iPhone. | 94 | F-4 |
| F-4 | Packer en dispositivo: CPython embebido + `patch_nso` en proceso, rewriter `--target apple` empaquetado, importador C con llamante (9 fuentes `import/` hoy muertas) y validación real de claves/firmware, perfiles (`DM_PROFILE_PATH`, `profile.bin` vía Rust kits; FC 27 sin `shader_map.tsv`, viene del kit), reuse + cola reanudable (hoy rebuild 5–40 min y una interrupción tira el trabajo). | 90, 92, 93, 97, 99 | Construir en el iPhone |
| F-5 | Gráficos, corrección: OP_WAIT_EVENT/SYNC descartados (partir sumisión y esperar en CPU, o portar cola `nq_*`; no renumerar), DrawTexture doble base con segundo pool, `copy_stride` persistente entre command buffers, textura GL→NVN vía `mtl_tex_init_gl` (hoy `nvn_gl_tex_desc=0`, textura negra), tablas `pnamiibo`/`pnforce` con `plat_table()` (símbolos ELF `__start/__stop` muertos en Mach-O: registros amiibo/online se pierden en silencio). | 63, 65, 67, 72 | Fidelidad visual |
| F-6 | Gráficos, rendimiento/completitud: `exec_rest`/`sub_index` no-op, `tex_write_region` directo (`mtl_tex_write_subregion`), sparse/shadow con aliasing (`vpool_map`; `vpool_reserve` hasta 64 GB puede fallar en LiveContainer), record corrupto que aborta la traducción entera, alloc por submit, huecos gpb (`event_cpu_signal` solo aviso, `queue_wait_fence` serializa colas con riesgo de deadlock, present sin HDR, `tex_flushed` descarta retorno, pool place sin colocación). | 66, 68, 70, 79, 80 | Rendimiento |
| F-7 | Stubs weak del adaptador sin definición fuerte (32): `front_ios_boot` no-op bloquea arranque; Joy-Con desdoblado/web/menú/multiusuario/oe-save/SSL guest muertos. Cada uno: implementar o declarar muerto en la UI. | 61, 62 | F-1 |
| F-8 | Política thermal (bajar resolución/fps en `.serious`; hoy solo lectura sin °C/W inventados) y vsync 120 Hz cableado (base lista: `CADisableMinimumFrameDuration`, `CAFrameRateRange`; adaptador fijo a 60 y ajuste Swift sin aplicar). | 62, 87, 89 | FC 27 sostenido |
| F-9 | Re-auditoría de red **al cablear el host**: SSL/web/LAN/Nextendo enlazados pero inalcanzables hoy; en cuanto F-1 los haga alcanzables, repetir §5 antes de entregar. | 56 | Entrega con host |
| F-10 | ~25 toggles guardados y jamás leídos (pantallaInicio, rotación, avisos, vistaDesarrollador…): cablear o declarar «sin efecto aún» en la propia fila. Incluye niveles de overlay (salvo Apagado no cambian nada) y ajustes sin efecto ni en vista previa. | 32, 38 | Confianza UI |
| F-11 | Fidelidad app: setup 5 pasos con buscar kits y carpeta no saltable + validación claves/firmware; temas en pantallas Form (media app clara con tema oscuro); `.pnc` zip v2 original; 644 interruptores con significado en inglés (traducir o buscar también en español); validación de interruptores por tipo; búsqueda de ajustes que navegue a la fila, no solo a la sección. | 21, 25–27, 34, 39 | Paridad Android |
| F-12 | Biblioteca/página: `tiempoJugado` se escribe (sin él «Continuar» nunca aparece y dos órdenes son inertes); `.nup` sin base no marca «Listo»; carátulas en memoria con límite total; despacho por título en español frágil → id estable; companion valida tipo de archivo; Mii vista previa completa o declarada parcial (ya declarada); amiibo doble interruptor global/juego con lógica combinada; partidas: carpeta propia con selector; mods/trucos: reimportar actualiza, export sin desactivados (o declarado); catálogo que no decodifica avisa, no «Juegos (0)» en silencio. | 22–24, 28–31, 35 | Uso diario |
| F-13 | Errores FFI de kits en inglés → mapear a español en UI; rechazo Vulkan/Turnip/lsfg/segunda pantalla ya correcto, mantener. | 51 | Kits |
| F-14 | Feed de kits: UI + descarga **solo con permiso** + delegaciones/revocaciones (verificador Rust ya existe; hoy 0 % de superficie, coherente con nada-sin-permiso). | 50, 53 | Kits al día |
| F-15 | Document types `.pnk` en Info.plist (abrir un kit desde Archivos). | 2 | Comodidad |
| F-16 | Reproducibilidad: fijar actions por SHA, versión de xcodegen y registrar/fijar Xcode del runner (hoy solo se registran versiones, T8). | 12 | CI fiable |
| F-17 | Entitlement `extended-virtual-addressing` declarado para cuando el anfitrión lo conceda (hoy solo `increased-memory-limit`, que sin firma no viaja en la IPA). | 3, 86 | Memoria |
| F-18 | Online/Nextendo en iOS: hoy texto veraz («en Android funciona, en iOS aún no»); portarlo es fase propia, no un arreglo. | 33 | — |

### 1.3 Solo dispositivo (iPhone de Sebastián, en LiveContainer)

| # | Veredicto pendiente | Pasadas | Cómo se obtiene |
|---|---|---|---|
| D-1 | La IPA de la tanda 35 abre; setup/biblioteca/escaneo reales; icono cacahuete. | 1, 4, 21–23 | Protocolo paso 1 y 3. |
| D-2 | Sonda: JIT ejecutable sí/no, alias RW sí/no, memoria disponible y huella (dos lecturas). | 75, 82, 83, 85 | Protocolo paso 2. **Requiere F-0 antes.** |
| D-3 | Recorte de alias 5,5 GiB con perfil real >6 GiB (FC 27) y que el alias recortado no se quede corto para SDKs nuevos (~1 GB node area + VirtualAddressMemory). | 84 | Cuando F-1 arranque un pack; log `[mem] iOS: alias region trimmed…`. |
| D-4 | Memoria física real con pool guest 3.285 MiB + host/Metal sobre ~6 GB compartidos con LiveContainer; efecto de GetMoreRam sobre el App ID del anfitrión. | 85, 86 | D-2 + primera sesión F-1. |
| D-5 | Coste primer arranque MSL en runtime (`newLibraryWithSource`; `dmsh_build` con xcrun imposible en iPhone). | 95, 96 | Primera construcción/arranque. |
| D-6 | Permisos Bluetooth/red local/fotos saltan cuando el motor los pida y con texto en español; comportamiento al salir a Home en partida (hoy: kill probable, hasta F-2). | 19, 59, 88 | Sesión real. |
| D-7 | Si la app se cierra: `.ips`/log de LiveContainer + hora exacta, analizado antes de la siguiente build (regla de la casa: .ipa 8×, .ips 10×). | — | Protocolo «Si algo falla». |

### 1.4 Decisión de Sebastián (o ya tomada)

| # | Decisión | Estado |
|---|---|---|
| DEC-1 | **Strip del binario: mantener símbolos** para diagnóstico. | **Tomada por el padre.** Coste medido y cuándo revisitar: §3. |
| DEC-2 | `Documents` expuesto por FileSharing (`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`, `Info.plist:25-28`): hoy nada sensible ahí; packs/saves/logs futuros quedarán visibles en Archivos. ¿Se mantiene (comodidad) o se cierra antes de F-1/F-4? | Pendiente; recomiendo decidir **antes** de que existan packs/saves. |
| DEC-3 | GetMoreRam sobre LiveContainer (memoria ampliada del anfitrión) si D-2/D-4 salen justos. | Pendiente de D-2. |
| DEC-4 | Feed de kits con descarga (F-14): solo con su permiso explícito por descarga, nunca automático. | Pendiente; por defecto: no descarga. |
| DEC-5 | Prioridad tras D-2: arranque host con pack hecho fuera (primer frame) vs NativeAOT/packer en dispositivo. El informe ordena host primero por riesgo; la última palabra es suya. | Pendiente. |

---

## 2. Sonda JIT/memoria: revisión y hueco bloqueante

### 2.1 Lo que la sonda hace bien (verificado leyendo el código)

- Prueba la cadena real que necesita el cargador: `mmap` RW → escribir un
  `ret` arm64 (`0xd65f03c0`) → `mprotect` RX → `sys_icache_invalidate` →
  ejecutar y volver (`PeanutsMotor.c:248-294`). Si `mprotect` se deniega,
  no ejecuta nada y el motivo queda en español con `strerror`.
- Alias aparte y correcto: `vm_remap` sin copia + `vm_protect` RW +
  escribir por el alias y comprobar que se ve en el origen
  (`PeanutsMotor.c:298-319`), que es exactamente el patrón de
  `plat_mem_alias` (`engine/apple/plat/plat_apple.c:116-130`).
- Memoria con las dos cifras que importan: `os_proc_available_memory()`
  (antes de que el sistema mate el proceso) y `phys_footprint`
  (`PeanutsMotor.c:323-332`).
- Serializada con su propio mutex por los manejadores de señal, restaura
  los manejadores anteriores, libera páginas y alias, y deja la línea en
  el registro del puente (`[puente] sonda: …`), que ya se comparte desde
  Ayuda. El detalle en español está listo para mostrar tal cual.

### 2.2 El bloqueante: nadie la llama (I-0)

`PuenteMotor.sonda()` existe (`PuenteMotor.swift:46-65`) pero **ninguna
vista la invoca**: búsqueda en todo `ios/PeanutsIOS/*.swift` → cero
llamantes. Los botones de Ayuda son «Comprobación de preparación»
(`AjustesGlobales.swift:438`, que dice «el JIT se comprueba… al jugar») y
«Autoprueba de gráficos» (`:450`, solo estado+versión). Consecuencias:

1. Sebastián **no puede** obtener el veredicto D-2 con la IPA de la
   tanda 35 tal cual, aunque el CI salga verde.
2. Riesgo de dead-strip: una función Swift sin llamantes y el objeto C
   referenciado solo desde ella pueden desaparecer del binario sin que
   ningún assert actual lo note (los asserts de CI cuentan `pnk_*`, no
   `pn_motor_sonda`). Es el mismo patrón de la pasada 7/8.
3. El protocolo (`05-protocolo-prueba.md`) ya está escrito para el botón
   «Sonda JIT y memoria» en Ayuda; falta solo cablearlo (F-0, §4 paso 1).

### 2.3 Límites honestos de la sonda (declarar, no esconder)

- **«Sin matar el proceso» es casi verdad, no verdad entera.** La ejecución
  va tras `sigsetjmp` con manejadores de SIGBUS/SIGSEGV
  (`PeanutsMotor.c:276-292`), pero un SIGKILL de firma de código al
  ejecutar página no firmada **no se puede interceptar** — el propio
  comentario lo admite (`:205-212`). La cabecera y Swift prometen «sin
  matar el proceso» (`PeanutsMotor.h:102`, `PuenteMotor.swift:36`):
  conviene suavizar el texto a «si el JIT se deniega, veredicto sin
  cerrar; un cierre al tocarla también es un “no”». El protocolo ya lo
  explica así a Sebastián.
- SIGILL/SIGTRAP no están cubiertos; un fallo de otro hilo durante la
  ventana armada caería en el manejador de la sonda (`g_sonda_armada` es
  global) y haría `siglongjmp` indebido o `_exit(128+sig)`. Ventana
  mínima y mutex propio: riesgo bajo, pero real si F-1 arranca hilos del
  guest y alguien toca la sonda en partida. Mitigación futura: sonda
  solo desde Ayuda sin juego en marcha, o comprobar el hilo en el
  manejador.
- Prueba **una página** y un `ret`: no prueba reservas grandes (D-3/D-4),
  ni alias de una región RX ya ejecutándose (cheats), ni W^X dual. Es el
  veredicto de puerta, no el de sesión completa.
- `mmap_rw` se marca antes de escribir el `ret`; si la escritura
  fallara, el detalle lo taparía el motivo posterior. Menor.

Nada de esto invalida la sonda: invalida prometer más de lo que mide.

---

## 3. Strip: decisión documentada (DEC-1)

**Decisión (padre): mantener los símbolos en el binario** durante la fase
de diagnóstico en dispositivo. No se añade strip al workflow ni a
`project.yml` en esta tanda.

**Coste medido** sobre la IPA #84 entregada (binario 16.892.216 B,
LINKEDIT 38,8 %, 124.914 símbolos según pasada 10), aplicando
`llvm-strip` a una copia fuera del repo:

| | Sin strip (hoy) | Con strip | Diferencia |
|---|---|---|---|
| Binario | 16.892.216 B (16,11 MiB) | 10.609.008 B (10,12 MiB) | **−6.283.208 B (−5,99 MiB, −37 %)** |
| Binario en zip (nivel 9) | 5.376.081 B | 4.442.395 B | **−933.686 B (~−0,89 MiB)** |
| IPA completa #84 | 5.492.095 B | ~4,56 MB estimados | ~−0,9 MB de descarga |

Es decir: el coste real de mantener símbolos es **~6 MB instalados y
~0,9 MB de IPA**, no un problema de memoria en ejecución (LINKEDIT no es
residente; `__bss` 48 MB es virtual hasta tocarse, pasada 10/100). A
cambio, un `.ips` de Sebastián se simboliza directamente contra este
binario sin necesitar el dSYM/linkmap exactos de ese CI — justo lo que
hará falta en D-1/D-7. Nota: las rutas del runner viajan en los símbolos
(pasada 10); no contienen secretos, pero es otra razón para revisitar.

**Cuándo revisitar:** cuando (a) el arranque del host funcione en el
dispositivo y los cierres dejen de ser el frente principal, o (b) el
tamaño empiece a doler (packs/kits en la app), o (c) se prepare una
entrega «para otros». Entonces: strip en CI + dSYM y linkmap archivados
como artefactos con el sha256 de la IPA (el workflow ya sube linkmap y
registra sha256, `ios.yml:146,177,189-194`), y assert de que los 11
`pnk_*` siguen localizables por `dlsym` tras el strip (son T globales;
un strip que los oculte rompería KitsPnk en silencio).

---

## 4. Plan de integración ordenado (frentes 1–4 + tanda 35)

Sin fingir: nada de lo siguiente está compilado hasta que el CI lo diga.
Cada paso declara qué verifica y qué **no** verifica.

### Paso 0 — Cerrar la tanda 35 tal cual (en curso)

- Subida de la tanda 35 por el padre (este frente no sube nada).
- **Verifica:** CI verde = compila y enlaza en macos-26, 11 `pnk_*`,
  arm64/minos 26.0/sin firma, host_msl no enmascarado, sha256 registrado.
- **No verifica:** que abra, que la sonda esté en el binario (§2.2), que
  ningún arreglo T6 se comporte en pantalla. Eso es D-1/D-2.

### Paso 1 — F-0: botón de la sonda (antes de entregar IPA a Sebastián)

Archivos a editar (existentes, por el frente que integre, no este):
`ios/PeanutsIOS/AjustesGlobales.swift` (botón «Sonda JIT y memoria» en
Ayuda junto a `:438`, muestra `PuenteMotor.sonda().texto` en el aviso ya
existente y lo deja en el registro) y, si se quiere, `textoRegistro`
(`:465`) para ejecutar/incluir la sonda al compartir. Opcional y
recomendado: assert en `.github/workflows/ios.yml` de que
`_pn_motor_sonda` aparece en el binario (mismo patrón que el conteo
`pnk_*`, `:161-165`), para que el dead-strip no se la coma en silencio.
Suavizar de paso el texto «sin matar el proceso» (§2.3) en
`PeanutsMotor.h:102` / `PuenteMotor.swift:36`.
- **Verifica:** CI verde + símbolo presente. **No verifica:** el veredicto
  JIT (eso es D-2, con el protocolo).

### Paso 2 — Integrar entregas de frentes 1–4, una a una

Para cada frente, en este orden y sin mezclar dos frentes en un mismo CI
si tocan el mismo archivo:

1. **[HUECO F1]** archivos nuevos: ______ · ediciones a existentes: ______
   · qué pendiente F-__ cierra: ______ · cómo se verifica: ______
2. **[HUECO F2]** idem.
3. **[HUECO F3]** idem.
4. **[HUECO F4]** idem.

Reglas de integración (del propio historial del proyecto):
- Si un frente añade fuentes al motor, hay que regenerar
  `ios/project.yml` con `tools/generar_proyecto_motor.py` (no editarlo a
  mano; su cabecera lo dice) y el manifiesto con su `--check`; si añade
  recursos al bundle, declararlos en el generador como se hizo con
  `root_keys.toml`/licencias (`project.yml:886-893`).
- Si un frente añade símbolos que la UI busca por `dlsym` o funciones
  puente nuevas, añadir su assert/contador en CI en el mismo paso
  (lección pasadas 7/8 y §2.2).
- `ci-repo/` se regenera **una sola vez al final** de la integración, por
  el padre, con `tools/preparar_ci_repo.py`; ningún frente lo regenera
  por su cuenta en paralelo.
- Cada CI rojo se lee del `build.log`/artefacto real antes de tocar
  código (método de las 34 tandas); un verde no se anuncia como
  «funciona en el iPhone».

### Paso 3 — Entrega a Sebastián y veredictos DISP

- IPA del CI verde de los pasos 0–2 + `05-protocolo-prueba.md` tal cual.
- **Verifica:** D-1 y D-2. Con D-2 = «sí/sí», el siguiente frente es F-1;
  con «no», se revisa la activación JIT en LiveContainer/SideInstaller
  antes de escribir más código de arranque.

### Paso 4 — F-1 arranque host (siguiente fase, orden del informe)

Pack hecho fuera → primer frame + log exportable → F-2 pausa/parada →
F-9 re-auditoría de red → D-3/D-4 con perfil real. Esperar el destape de
duplicados/weak sin definición (F-1) en el primer enlace que tire del
host: es error de enlace, no corrupción silenciosa (pasada 77), pero
puede llevar varias tandas; no prometer fecha.

### Paso 5 — Construcción en dispositivo

F-3 (NativeAOT en CI, experimento aislado, puede ir en paralelo al
paso 4) → F-4 packer/importador/perfiles/reuse → juego pequeño → FC 27
midiendo memoria/thermal (F-8, D-4). F-5/F-6 gráficos entran cuando haya
frames que corregir; F-10/F-11/F-12 (UI) pueden intercalarse en tandas
sin motor porque no bloquean D-2 ni F-1.

---

## 5. Seguridad y privacidad: evidencia

Método: búsqueda en el árbol actual (no en `ci-repo/`, que es copia).
«Sin coincidencias» significa que el patrón no aparece en los fuentes
indicados; no es una prueba formal, y §5.3 marca dónde caduca.

### 5.1 Nada descarga sin permiso — hoy, en la capa que se ejecuta

- **Swift no tiene red:** cero coincidencias de `URLSession`,
  `NWConnection`, `WKWebView`, `URLRequest`, `dataTask`, `downloadTask`,
  `uploadTask` y URLs `http(s)://` en `ios/PeanutsIOS/*.swift`. La capa
  que hoy se ejecuta no puede descargar ni queriendo (pasada 55,
  re-verificada).
- «Comprobar actualizaciones» solo muestra un aviso; no comprueba ni
  descarga nada (`AjustesGlobales.swift:411-412`). El texto promete
  permiso previo: hay que mantenerlo cuando F-14 exista.
- **Kits:** entran solo por el selector de archivos del usuario
  (`Vistas.swift:867` fileImporter), se copian a Application Support/kits
  (`:896-927`) y se verifican localmente con el FFI Rust (`:933`). El
  verificador no tiene cliente de red: en `engine/kits/ios-pack-ffi/src/`
  no hay `reqwest`/`ureq`/`curl`/`TcpStream`; la única URL es un ejemplo
  en un test (`lib.rs:469`, `example.com`). Las URLs de
  `engine/kits/Cargo.toml:22-24` son dependencias de compilación fijadas
  por rev, vendorizadas offline, no descargas en el iPhone.
- **Feed:** sin UI ni descarga (pasada 53); `verificarFeed` existe en
  `KitsPnk.swift:151` sin llamante. Coherente con nada-sin-permiso.
- Confianza de kits: `root_keys.toml` del bundle contiene **claves
  públicas** raíz (cabecera del propio archivo: «Root public keys»), se
  carga al arrancar (`PeanutsIOSApp.swift:57-63`) y no sale del
  dispositivo. No es material secreto del usuario.

### 5.2 Claves y juegos no salen

- Claves/firmware/carpeta se registran **solo como bookmark** con alcance
  de seguridad + nombre de archivo (`PeanutsIOSApp.swift:359-366` crea el
  bookmark; `:386-410` guarda bookmark y nombre, nunca el contenido).
  Swift no lee ni copia `prod.keys` (pasada 57, re-verificada: las
  menciones a `prod.keys` en Swift son textos y el bookmark).
- Sin ruta de subida: no hay red en Swift (arriba) y los únicos
  `ShareLink` comparten texto que el usuario elige compartir
  (registro `AjustesGlobales.swift:458`, env.txt `Interruptores.swift:87`,
  registro por juego `PaginaJuego.swift:779`/`EnJuego.swift:182`,
  trucos, .pnc, Mii). El registro compartido lleva versión, nº de juegos,
  estado del motor y registro del puente (`AjustesGlobales.swift:465-475`):
  sin rutas absolutas ni claves. Ojo futuro: el registro del host (F-1)
  puede meter rutas/title IDs; revisar su contenido antes de compartir
  por defecto.
- Estado guardado local en el contenedor, con `.bak` (`PeanutsIOSApp.swift`
  escritura atómica); bookmarks en UserDefaults. Nada sincroniza fuera.
- Permisos declarados casan con el código y están en español:
  Bluetooth, red local + Bonjour `_http._tcp`, fotos add-only
  (`Info.plist:46-55`); sin cámara ni micrófono (pasadas 19/59).
- Repo/IPA sin secretos, juegos ni claves de usuario (pasada 20); la IPA
  #84 inspeccionada trae solo binario, Info.plist, PkgInfo y los dos JSON.

### 5.3 Dónde caduca esta verificación (vigilar, no dar por eterno)

1. **Al cablear el host (F-1)** entran en juego SSL/web/LAN/Nextendo del
   motor (`engine/apple/host/hle_ssl_apple.m`, `web_apple.m`,
   `lan_discovery.m` ya están en el target, `ios/project.yml:29-35`;
   `engine/peanuts/peanuts/net/pn_net.c:285,603` abre sockets y resuelve
   DNS, con redirección Nextendo en `:803`). Hoy inalcanzables sin
   arranque (pasada 56); el día que sean alcanzables, el juego —no la
   app— podrá hablar con la red como en el original, y hay que
   re-auditar qué sale (F-9) y decirlo en la UI antes de la primera
   sesión, no después.
2. **`Documents` expuesto** (DEC-2): `UIFileSharingEnabled` +
   `LSSupportsOpeningDocumentsInPlace` (`Info.plist:25-28`) harán
   visibles en Archivos los packs/saves/logs que F-1/F-4 creen ahí.
   Decidir antes de crearlos; Application Support (donde ya van los
   kits) no se expone así.
3. **Feed/actualizaciones (F-14):** la primera descarga real debe pedir
   permiso explícito y verificar firma antes de instalar; el verificador
   Rust ya existe para eso.
4. **Símbolos en el binario** (DEC-1): rutas del runner y nombres de
   funciones viajan en la IPA; sin secretos, pero no es una entrega
   «limpia» para terceros hasta el strip de §3.

---

## 6. Qué significa «solucionado» a partir de ahora (criterio de cierre)

Un pendiente se cierra solo con su evidencia, no con su intención:

- **T35/F-__ de código:** CI verde con asserts + (si toca UI) captura o
  veredicto DISP. «Está en el árbol» es estado, no cierre.
- **DISP:** la línea/captura de Sebastián según el protocolo, pegada en
  el informe de la tanda que lo cierre.
- **DEC:** la decisión escrita aquí o en el informe de tanda, con su
  coste (como DEC-1 en §3).
- Todo lo demás sigue en el inventario §1 con su número; ningún pendiente
  desaparece por no mencionarlo en una tanda.

Huecos que este frente deja expresamente para integrar: dueño y archivos
de F1–F4 (§4 paso 2), veredictos D-1/D-2, y DEC-2/DEC-5.
