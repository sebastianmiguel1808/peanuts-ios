# Auditoría 400 pasadas — frente motor/host/Metal/sparse/JIT, pasadas 61-80 (2026-12-28)

Frente: `engine/apple` + `engine/puente` salvo PackerBackend. Sin repetir
`analisis-100-paridad.md` ni `100p-61-80.md` (leídos): todo lo de abajo es
nuevo o cierre de un pendiente declarado allí, marcado como tal. Incluye la
2ª vuelta de Claude (TXM, x18/TLS, 4K/16K, afinidad, tracking GPU por
alias, GC/unwind, fast-math, trampolines, FPCR, FD) y la de ChatGPT
(vm_remap/shadow/materialización, shim serial vs concurrente, ABI, segunda
sesión). Nada regenerado de ci-repo, nada subido a GitHub. ObjC/Metal/Swift
sin compilar en esta VM (sin SDK Apple): lo marcado pendiente lo decide la
CI/el iPhone.

## 61. TXM/JIT: sonda, trampolines y ventana de señales

Evidencia: `PeanutsMotor.c` sonda (mmap RW → `mov w0,#42; ret` → mprotect
RX → icache → ejecutar tras sigsetjmp). Hallazgos nuevos, corregidos:
(1) el manejador SIGBUS/SIGSEGV de la sonda era de todo el proceso: un
fallo de **otro hilo** en la ventana saltaba al `sigjmp_buf` de la sonda
(UB, pila ajena) o moría en `_exit(128+sig)` tapando la cadena crash/dirty.
Ahora solo salta el hilo dueño y el resto se entrega al manejador previo
(SA_SIGINFO, SIG_IGN y SIG_DFL incluidos) — `PeanutsMotor.c:258`.
(2) El veredicto negativo se cacheaba para siempre: una sonda antes de que
LiveContainer adjunte el JIT condenaba el proceso a «sin JIT» aunque el JIT
llegara después. Ahora solo se cachea el éxito, o el fallo con el juego ya
preparado/en marcha (cuando repetir pisaría la cadena del host) —
`PeanutsMotor.c:408`. Pendiente de dispositivo: que quepa la arena TXM
entera (ya declarado en la pasada 63 anterior, no se repite como nuevo).

## 62. x18/TLS y FPCR por hilo

Evidencia: slots TSD reales (corregido en la tanda anterior, no se repite);
gate `engine/peanuts/host/entry.S` guarda/restaura x0-x28, q0-q31, NZCV,
FPSR y FPCR (líneas 57-119, fuera de mi frente, solo lectura); macros
PLAT_UC_* en Apple leen `__ns.__v/__fpsr/__fpcr` directos, sin pasar por
`plat_uc_fpsimd` (que devuelve NULL y en Apple no se usa). Hallazgos
nuevos en `plat_apple.c`: (1) `plat_slot_value` se anunciaba segura en
señal pero llamaba `pthread_once`, que no lo es; ahora lee una bandera
atómica y devuelve NULL si nadie inicializó — `plat_apple.c:289`.
(2) `plat_slot_check` dejaba el slot K18 a NULL al salir, borrando el x18
previo del hilo si el chequeo corría tras fijarlo; ahora guarda/restaura —
`plat_apple.c:310`. Sin hallazgo en FPCR: cada hilo guest entra/sale por
el gate con su FPCR guardado; el host no hereda redondeo del guest.

## 63. Páginas 4K/16K, vm_remap/shadow y materialización (plat)

Evidencia: `plat_mem_alias/alias_at/reserve/read/write/region` contra los
llamantes (`hle_svc.c` process_view suelta el rango si alias_at falla).
Corregido: (1) `plat_mem_write` truncaba `len` a `mach_msg_type_number_t`
(32 bits): >4 GiB escribía `len mod 2^32` diciendo éxito; ahora por trozos
— `plat_apple.c:97`. (2) `plat_mem_alias_at`: si `vm_protect` fallaba tras
el remap OVERWRITE, el alias quedaba puesto y el llamante creía el destino
libre mientras seguía aliasando el módulo; ahora se desmapea (hueco que
faulta, no alias silencioso) — `plat_apple.c:150`. (3) `plat_mem_reserve`
no comprobaba el `vm_protect(PROT_NONE)`: una denegación devolvía memoria
RW donde se espera guardia inaccesible; ahora NULL — `plat_apple.c:172`.
(4) `plat_zone_memalign` caía a `aligned_alloc` sin redondear `n` a
múltiplo de `align` (UB que la zona no exige) — `plat_apple.c:199`.
(5) `plat_ptrmap_set` giraba para siempre con el mutex tomado si la tabla
se llenaba tras un crecimiento fallido por OOM — `plat_apple.c:244`.
(6) SHA-256 truncaba a `CC_LONG` (32 bits) en update y en el one-shot —
`plat_apple.c:478`. (7) `plat_queue_drain` desde un trabajo de la propia
cola serial era deadlock seguro; ahora se detecta y se sale —
`plat_apple.c:415`. Sin hallazgo nuevo en la materialización sparse: el
shadow alias ya caía a la fuente si no era escribible (tanda anterior).

## 64. Shim GPU: serial vs concurrente, ABI de records y débiles

Evidencia: `g_piezas/g_index/g_sub_serial` son globales sin cerrojo propio;
el contrato es `g_sub_mu` (nvn_present.c lo toma en submit; nvn_sync.c en
wait/forget; gpb_present/finish/drain lo toman para forzar). Dentro de ese
contrato no hay carrera nueva; fuera de él (un llamante futuro sin
g_sub_mu) el shim no se defiende: declarado, no corregido a ciegas.
Corregido: (1) los 57 `DEBIL` eran `__attribute__((weak))` pelado, que en
Mach-O **no** es referencia débil: un `mtl_*` ausente tumbaba el enlace en
vez de valer NULL como promete la cabecera; ahora `weak_import` en Apple
(los 57 tienen definición en el árbol, verificado por script, así que el
enlace actual no cambia) — `gpb_metal_shim.c:61`. (2) `traducir` leía el
payload de JUMP/CALL/FENCE_SYNC/WAIT_*/SIGNAL_EVENT/BIND_TEX1 sin
comprobar `h.size`: un record corto leía más allá del buffer; ahora tamaño
mínimo por op — `gpb_metal_shim.c:554`. (3) el spinlock de `hueco` quemaba
CPU; `sched_yield` — `gpb_metal_shim.c:135`.

## 65. Esperas GPU (gpb_esperas): sincronización y válvulas

Corregido: (1) al drenar en lote, una espera GL (`sync_fenced==3`) que no
era cabeza entraba en el lote **sin** esperar su fence (solo la cabeza pasa
por `esperar_gl`); ahora corta el lote — `gpb_esperas.c:336`. Probado en
harness: cabeza evento + segunda GL ⇒ `gl_esperas=1`. (2) La tabla de
señales encoladas (256) nunca desalojaba: tras 256 palabras distintas en
la vida del proceso, toda señal nueva quedaba sin registrar y cada espera
aparcaba hasta el tope de 200 ms; ahora desaloja una completada —
`gpb_esperas.c:57`. Probado: 300 palabras + señal 301 en vuelo pasa
encolada sin aparcar. (3) `gw_nota` hacía crecer `cpu` sin tope (overflow
con signo a la larga) y un timeout reseteaba el veto de gate (-1000000 → 0)
reabriendo la espera CPU que ya había agotado; ahora tope y veto estable —
`gpb_esperas.c:102`. (4) `esp_esperar_logico` al sondear (timeout 0) un
fence lógico podado caía a esperar el número como si fuera físico (un fence
ajeno); ahora completado — `gpb_esperas.c:456`. Pendiente declarado:
`DEC_ESPERA_GL` espera con `UINT64_MAX` bajo `g_sub_mu`; si el fence GL
necesitara una sumisión que espera ese cerrojo, deadlock — no hay evidencia
de ese ciclo en el árbol (dm_gl_wait_serial no toma g_sub_mu), queda como
riesgo a vigilar en dispositivo, no como corrección a ciegas.

## 66. Dirty tracking: escrituras GPU por alias, sparse y shadow

Evidencia: `nvn_dirty.c:1121-1157` `gpu_written_cb` serializa con PG_BUSY
por CAS, sella generación y `watch_signal(clear=0)` manteniendo PG_PROT y
los bits WATCH_SPARSE/WATCH_SHADOW para escrituras posteriores; las páginas
PG_NONE también se sellan. Revisado el orden BUSY/mprotect y el anillo
sparse: sin hallazgo nuevo. Nota: una escritura GPU sobre página PG_OPEN
(bulk del decodificador) se sella por la rama else sin tocar estado, que es
lo correcto (el hash de cierre volverá a sellar si cambió). Pendiente de
dispositivo: coherencia real alias↔fuente bajo vm_remap con GPU escribiendo
por el alias (ya declarado en tandas anteriores).

## 67. Formatos Metal (nvn_fmt_mtl) contra la tabla de bytes (nvn_tex)

Evidencia: harness que cruza los 0xA2 formatos: 14 sin equivalente Metal
(los N declarados: UI2F/I2F de 3 componentes, RGB10A2 firmado…), 0 con
Metal pero sin bytes-por-bloque, swizzles dentro de rango, ASTC LDR
204-218 y sRGB 186-200 con el hueco 209/191 en 8x5 como manda Metal.
Sin hallazgo nuevo; BC/D24S8/geometry ya declarados en la tanda anterior.

## 68. Fast-math y opciones de compilación Metal

Evidencia: guest en vivo (`lib_from_file` fallback) compila con
`preserveInvariance=YES, mathMode=Relaxed, languageVersion=4.0`
(nvn_mtl.m:14619); VK RT igual en Relaxed y la conversión de buffers en
Safe (hle_vk.m:454/3963); host_msl precargado por `tools/host_msl.py` sin
flags de math (default del compilador) y su fallback en runtime con
`options:nil` (default fast) — coherentes entre sí, no se toca: cambiar el
fallback a Relaxed lo haría **distinto** del metallib precargado.
`dev_lib` (diagnóstico DM_NVN_HILITE/TEXDUMP) compila con nil: solo
diagnóstico, declarado. Sin corrección; pendiente de dispositivo si un
shader guest compilado en runtime difiere del precargado por mathMode.

## 69. Present, fences y esperas largas en nvn_mtl (muestreo dirigido)

Evidencia: grep de `waitUntilCompleted` (14 sitios), `dispatch_group_wait
FOREVER` (archive/PSO), semáforos. Los waitUntilCompleted son de copias/
readbacks acotados y del drain de suspensión; ninguno bajo `g_sub_mu`
salvo vía gpb_drain, que suelta el cerrojo antes de `mtl_drain`. Sin
hallazgo nuevo corregible sin dispositivo; el riesgo de un CB que nunca
completa en suspensión queda como veredicto de log (ya declarado).

## 70. Afinidad/QoS de hilos y política RT

Evidencia: no hay afinidad CPU (THREAD_AFFINITY no existe en iOS); QoS por
colas dispatch y `pthread_set_qos_class_self_np` en present/audio; RT por
`thread_policy_set` time-constraint con retiro por stall (nvn_rt_apple.c).
Corregido: `rt_on/rt_frame_on/rt_comp_fixed_ms` cacheaban el env en un
`static int` pelado leído/escrito por acquire y encode a la vez la primera
vez (carrera, LOG doble); ahora atómicos con CAS y aviso una vez —
`nvn_rt_apple.c:20`. Pendiente: `thread_selfcounts` es API privada de
libSystem (declarada en el propio archivo); si faltara en una versión,
enlace roto — verificado solo por CI/dispositivo.

## 71. Señales, unwind y GC del código generado

Evidencia: no hay registro de eh_frame/unwind para código guest en
engine/apple ni puente (grep vacío); el crash handler lee registros por
PLAT_UC_* y el gate restaura estado sin desenrollar guest. Consecuencia
declarada: una excepción C++ guest que cruzara a host no tiene unwind
válido — el diseño ya lo asume (el guest no lanza a través del gate).
Altstack del hilo host: estática de 64 KiB en ArranqueHost, un solo hilo.
Sin corrección; la sonda de la pasada 61 era el único sitio que pisaba la
cadena de señales sin entregar al previo, ya corregido.

## 72. Límite FD, log y entorno de arranque

Corregido: (1) el límite de descriptores se subía a 4096 en
`peanuts_host_main`, pero la **precarga** corre antes que main y comparte
los 256 de iOS con la biblioteca y el packer; ahora se sube en
`preparar_interno` antes de precargar, mismo tope que main —
`ArranqueHost.c:349`. (2) `abrir_registro` marcaba «abierto» antes de
abrir: un primer fallo (carpeta inexistente) envenenaba el log para todo
el proceso y ningún reintento lo abría; ahora solo marca tras dup2 con
éxito, y dup2 se comprueba — `ArranqueHost.c:252`. (3) `crear_directorio`
aceptaba EEXIST aunque el componente fuera un **archivo**: el env acababa
apuntando a un archivo como carpeta; ahora verifica S_ISDIR —
`ArranqueHost.c:96`.

## 73. Segunda sesión y estado residual de arranque

Corregido: (1) si `pthread_create` del hilo host fallaba,
`g_hilo_lanzado` quedaba a 1: un reintento que preparara bien nunca
arrancaba (`front_ios_boot` volvía en silencio); ahora se resetea —
`ArranqueHost.c:593`. (2) EN_MARCHA se ponía tras crear el hilo: un host
que terminara al instante ponía TERMINADO y era pisado a EN_MARCHA; ahora
antes de crear. (3) `pn_arranque_mensaje/front_ios_boot_message` devolvían
`g_mensaje` sin cerrojo: lectura rasgada mientras `rechazar` reescribe en
otro hilo; ahora copia thread-local bajo mutex — `ArranqueHost.c:475`
(`pn_arranque_codigo_salida` igual). (4) al reintentar tras ERROR se
liberaba el argv anterior mientras su hilo de precarga podía seguir
leyéndolo (use-after-free); ahora no se libera (dos cadenas por proceso) —
`ArranqueHost.c:422`. Pendiente ya declarado antes y no repetido como
nuevo: environ residual tras ERROR y foco perdido sin capa.

## 74. Constructor: cola, cancelación y progreso

Corregido: (1) el contexto de progreso no estaba atado a su trabajo: un
backend que guardara el ctx y reportara tarde escribía el progreso en el
trabajo **nuevo** que ocupara `g_actual`; ahora el ctx lleva su trabajo y
se ignora si no es el actual — `ConstructorJuego.c:66`. (2)
`hechos*100/total` desbordaba con cuentas enormes; se capa hechos a total
antes — `ConstructorJuego.c:144`. (3) `json_escapar` truncaba partiendo
caracteres UTF-8: JSON con bytes inválidos que Swift lee vacío; ahora
retrocede al inicio del carácter incompleto sin perder uno completo —
`ConstructorJuego.c:513`. Sin hallazgo en la espera de permiso (respuesta
y cancelación bajo el mismo mutex/condvar, sin wakeup perdido).

## 75. Front iOS: ciclo de vida, HDR y alertas bloqueantes

Corregido: (1) `front_user_select_ios/front_text_input/front_message`
esperan un semáforo FOREVER mientras la alerta se presenta en la cola
principal: llamados desde el hilo principal era deadlock seguro; ahora
devuelven cancelado/-1 en main — `front_ios.m:649`. (2) `front_layer_hdr`:
si el primer aviso llegaba antes de existir la capa, el bloque async salía
sin aplicar y el retorno temprano por «mismo modo» impedía reintentarlo
(HDR pedido y nunca puesto); ahora siempre encola y el bloque descarta si
ya está aplicado — `front_ios.m:506`. Pendiente: `front_ios_root()` crea
un DmRootVC nuevo en cada llamada (si Swift lo pide dos veces hay dos VC;
g_root solo se fija en viewDidAppear) — depende del llamante Swift, fuera
de mi frente, declarado para el padre.

## 76. Adaptador front: ABI de usuario, GL y ctl env

Corregido: (1) `nvn_gl_tex_desc` dejaba `flags` y `pkg_block_h` sin
inicializar (basura del llamante en el descriptor devuelto); ahora memset
previo — `front_adaptador.m:218`. (2) el apodo se truncaba partiendo UTF-8
y `stringWithUTF8String` devolvía nil (nombre vacío); ahora recorte en
frontera de carácter — `front_adaptador.m:45`. (3) `dm_gfx_ctl(NULL)`
crash en strncmp y `nvn_tex_follow_counts(NULL)` en memset; guardas
añadidas. Sin hallazgo en el mapeo de resultados de usuario (CANCEL→-1
fiel al original) ni en la tabla ctl env (64×64/256 con cerrojo).

## 77. Audio e input: callback RT y prompt de mandos

Evidencia: `au_render` no asigna ni loguea (snapshot cada 2000 callbacks,
Dekker con au_quiesce); `front_ctrl_support` espera semáforo FOREVER con
el prompt en main — mismo patrón que la pasada 75 pero en DmGamepad.m:1403
y sin guarda de hilo principal: si el host lo llamara desde main,
deadlock. No corregido aquí por no tocar DmGamepad en esta pasada sin
verificar su llamante (hle_hid guest, no main, según el diseño); declarado
como pendiente de una línea si se confirma el riesgo. Sin hallazgo en
sesión de audio/interrupciones (ya auditado antes).

## 78. Host: SSL, LAN, web y película

Evidencia: SSL con SecTrust sin callback que acepte rechazados y TLS 1.3
falla cerrado (hle_ssl_apple.m:3-4); LAN con cola serial y
`on_queue_sync` que no se sincroniza consigo misma; web offline con
esquema propio. Corregido en película: cinco `free+malloc` sin comprobar
marcaban la capacidad con `frm=NULL` y el siguiente memcpy/decode escribía
en NULL (VPX, Vorbis, AAC, AVC y el intercambio BGR); ahora realloc con
comprobación y caída veraz — `hle_movie.c:628,668,783,802,1372`, más el
`vhdr` sin comprobar. Sin hallazgo nuevo en SSL/LAN/web.

## 79. Texturas: layout, deswizzle y desbordes de descriptores

Corregido: `mip(s,l)` hacía `s>>l` con `l` de `levels/level` del guest sin
validar: `l>=32` es shift UB; guarda en las dos copias —
`nvn_tex.c:57`, `nvn_deswizzle.c:46`. Evidencia sin hallazgo: región de
deswizzle con cotas comprobadas (x0/wb/y0/hb/z0/nz), tile 2D/3D con
th/td acotados, `nvn_tex_write_linear` con span contra `l->size`. Los
desbordes `w*sx`/`blk` exigen dimensiones que NVN ya limita aguas arriba;
declarado, no corregido a ciegas.

## 80. Owner/archiver, fugas y residual entre sesiones del motor

Corregido: la caché de librerías host (`host_msl.m`) se claveaba por el
**puntero** del MTLDevice: un device liberado y otro nuevo en la misma
dirección heredaba las librerías del anterior (ABA); ahora `registryID` —
`host_msl.m:12`. Evidencia sin hallazgo: owner con os_unfair_lock en todas
las entradas revisadas, archiver con flock EX→SH y borrado por (dev,ino)
sin seguir symlinks, CFBridgingRetain con CFRelease en replace/delete.
Residual de segunda sesión declarado (sin corrección, un juego por proceso
lo hace inalcanzable hoy): `esp_init` no resetea colas/mapa/estadísticas si
se llamara dos veces, y `g_esperas_on` cachea el env para siempre; si algún
día hay segundo título sin _exit, hay que resetear ambos.

## Correcciones aplicadas (archivo:línea)

- engine/puente/PeanutsMotor.c:93,258,408 — env sin pisar ámbito global,
  sonda solo salta en su hilo y entrega al previo, fallo JIT no cacheado.
- engine/puente/ArranqueHost.c:96,252,349,422,475,593 — directorio-archivo,
  log no envenenado, FD 4096 antes de precarga, argv sin UAF, mensaje con
  copia, reintento de arranque posible.
- engine/puente/ConstructorJuego.c:66,144,513 — ctx atado a su trabajo,
  progreso sin overflow, JSON UTF-8 íntegro.
- engine/apple/plat/plat_apple.c:97,150,172,199,244,289,310,415,478 —
  vm_write/SHA por trozos, alias_at sin alias silencioso, reserve con
  guardia real, memalign, ptrmap sin giro infinito, slot señal-seguro y
  check que restaura, drain sin deadlock.
- engine/apple/gpb/gpb_esperas.c:57,102,336,456 — desalojo de señales,
  veto de gate estable, espera GL en lote, sondeo de fence podado.
- engine/apple/gpb/gpb_metal_shim.c:61,554 — weak_import, records con
  tamaño mínimo.
- engine/apple/front/front_ios.m:506,649 — HDR reintentable, alertas sin
  deadlock en main.
- engine/apple/front/front_adaptador.m:45,218 — apodo UTF-8, descriptor
  GL inicializado (+ guardas NULL).
- engine/apple/gfx/nvn/host_msl.m:12 — caché por registryID.
- engine/apple/gfx/nvn/nvn_tex.c:57 y gfx/tex/nvn_deswizzle.c:46 — mip.
- engine/apple/gfx/nvn/nvn_rt_apple.c:20 — env RT atómico.
- engine/apple/host/hle_movie.c:628,668,783,802,1372 — malloc comprobados.

## Verificación local

- `cc -fsyntax-only -Wall -Wextra`: puente (3), gpb_esperas, gpb_metal_shim
  (con include de nvn_obj/nvn.h), nvn_fmt_mtl, nvn_tex, nvn_deswizzle — OK.
- Harness host (/tmp, no en el árbol) enlazando esperas+constructor+sonda+
  arranque con stubs: drenado con GL en lote `gl_esperas=1`, 300 palabras
  de señal + 301ª encolada sin aparcar, sondeo de fence, JSON del
  constructor y sonda JIT ejecutando en x86_64 (`ejecutar=1`) — HARNESS_OK.
- Cruce de formatos por programa: 14 sin Metal (declarados), 0 con Metal
  sin bpb, ASTC con hueco correcto.
- ObjC (front_ios, front_adaptador, host_msl, hle_movie es C pero arrastra
  headers Apple) sin compilar en esta VM: CI decide, 10 análisis por fallo.

## Pendientes para el padre

1. Regenerar ci-repo y subir (prohibido en esta tanda): sin eso ninguna
   corrección llega a CI.
2. `front_ios_root()` crea un VC por llamada (pasada 75): confirmar que
   Swift lo pide una sola vez o cachearlo en el front.
3. Guarda de hilo principal en `front_ctrl_support` (DmGamepad.m:1403,
   pasada 77) si se confirma que puede llamarse desde main.
4. Dispositivo: TXM con arena real, coherencia GPU por alias, mathMode
   runtime vs precargado, thread_selfcounts presente, espera GL bajo
   g_sub_mu sin ciclo.
5. Si algún día hay segundo título sin _exit: reset de esp_init/g_esperas_on
   y del environ residual (pasadas 73/80).
