# Frente 3/5 — Gráficos: esperas GPU, DrawTexture, textura GL

Integrado en el árbol fuente (sin regenerar `ci-repo/`, sin subir nada).
CI #97 verde era el punto de partida; esto aún no ha pasado CI ni
dispositivo.

## Semántica exacta (investigada en ambos upstream)

- `OP_WAIT_EVENT` (Peanuts 54, nxnative 56): `p_wait_event{volatile
  uint32_t *val, mode, value}` de `nvnCommandBufferWaitEvent`. El
  trabajo posterior corre cuando la palabra vale: EQUAL exacto o
  GEQUAL_WRAP `(uint32_t)(actual-valor) < 0x80000000`. El productor
  puede enviarse **después** en otra cola NVN (Ocarina of Time: cola 5
  espera al productor de iluminación de la cola 1 enviado luego, cada
  frame; sin espera, iluminación del frame anterior).
- `OP_WAIT_SYNC` (55/57): `p_wait_sync{const sync_t *}`. Snapshot al
  enviar: sin cercar pasa (Sparking! ZERO); cercado por sumisión ya
  reproducida lo cubre el orden de la única cola; cercado por sumisión
  aparcada aparca tras ella; sync GL (`fenced=3`) espera al fence GL.
- Ambos originales **reordenan**, no esperan en GPU: Peanuts Vulkan
  aparca la cola en `vka_qsched.h`/`vka_worker.c` (poll 1 ms, tope
  200 ms, válvulas present/CPU-wait/backlog, gate aprendida para
  eventos CPU con semáforo Vulkan); nxnative parte la sumisión en
  nodos `NQ_EVENT/NQ_SYNC` en `nvn_queue.inc` y su worker reproduce
  otras colas antes (señal WRITE en vuelo exacta pasa sin completar;
  ADD espera a aterrizar).
- Equivalente Metal: `MTLSharedEvent` + `encodeWaitForEvent` **no**
  sirve para productor enviado después en la misma cola (el command
  buffer consumidor bloquearía la cola y el productor, detrás, nunca
  correría; la palabra guest además no es un evento Metal). nxnative
  usa shared events solo para su fence físico (`g_ev`,
  `waitUntilSignaledValue` en `mtl_wait`) y completion handlers para
  aterrizar señales (`post_complete` → `nvn_event_publish_gpu`). La
  espera real aquí es el mismo reordenado de los originales, dentro
  del shim.
- DrawTexture doble base: el recorder de Peanuts sumaba
  `CB(c)->tex_base/samp_base` al handle y `bound_handle` (nvn_mtl.m)
  volvía a sumar las bases de la cola al ejecutar. nxnative guarda el
  handle crudo y resuelve al ejecutar; `nvn_capture.c` ya lo leía así
  y `nvn_dpool.h` lo tenía como TODO. Igual en `OP_BIND_TEX1`: el shim
  sumaba las bases del record y `bound_handle` las de la cola.
- Textura GL: Peanuts Android comparte por AHardwareBuffer
  (`vka_gl.c`: desc crea la imagen compartida, bind registra el
  serial). En iOS la capa GL ya dibuja sobre `MTLTexture`, así que
  nxnative adopta esa misma textura (`mtl_tex_init_gl` +
  `dm_gl_retain_texture_2d`, formatos RGBA8/sRGB/R8/RG8). Aquí
  `nvn_gl_tex_desc` devolvía 0 veraz y la textura quedaba vacía/negra.

## Hecho e integrado

1. **`engine/apple/gpb/gpb_esperas.h/.c`** (nuevo, C puro, backend
   inyectado): predicado, tabla de señales encoladas (WRITE exacta
   pasa en vuelo, ADD aparca hasta aterrizar), decisión por espera,
   aparcado por cola NVN con orden interno, drenaje al enviar el
   productor / `nvnEventSignal` / poll 1 ms, gate CPU aprendida
   (2 liberaciones por memoria → espera CPU partida con tope y veto
   si agota), válvulas present/CPU-wait/finish/forget/tope 200 ms
   con log, fences lógicos en orden de envío con mapa a físicos
   (sync de `OP_FENCE_SYNC` pre-escritos al aparcar y re-escritos a
   lógico tras reproducir; `QueueFenceSync`/acquire/`SyncWait` ven
   lógicos y `gpb_wait` resuelve).
2. **Shim `gpb_metal_shim.c`**: la sumisión se colecciona en piezas
   partidas en cada WAIT (señales y syncs de cada pieza anotados),
   backend Metal (`mtl_queue_activate`+origen+`sub_begin`/`exec`/
   `sub_commit` por lote, `mtl_completed_fence`, `mtl_wait(_acq)`,
   `nvn_gl_sync_wait`), hilo poll pausado en suspensión,
   `gpb_present`/`finish`/`drain`/`queue_forget` fuerzan válvulas,
   `gpb_queue_wait_fence` aparca la cola en vez de esperar infinito
   bajo `g_sub_mu`, `gpb_event_cpu_signal` drena. Interruptores:
   `DM_GPB_ESPERAS=0` vuelve a descartar como antes,
   `DM_GPB_ESPERA_MS` cambia el tope.
3. **DrawTexture**: recorder guarda handle crudo (como nxnative; en
   Vulkan el op se salta, `not_yet`, así que Android no cambia) y el
   shim emite `OP_BIND_TEX1` crudo sin sumar bases. Una sola suma:
   `bound_handle` al ejecutar.
4. **Textura GL**: `SetGLTextureName` guarda el nombre siempre (como
   nxnative) y rellena el builder si desc puede; `TextureInitialize`
   adopta la imagen por `gpb_tex_init_gl`→`mtl_tex_init_gl` (serial
   registrado, `o->d` desde la MTLTexture, sin almacenamiento guest;
   formato no soportado → devuelve 0 como nxnative).
   `nvn_gl_tex_desc` real en `front_adaptador.m` leyendo la
   MTLTexture del nombre GL (mismos 4 formatos); bind/release no-op
   coherentes (la imagen vive en la tabla de seriales).
5. **Proyecto**: `tools/generar_proyecto_motor.py` ejecutado en el
   árbol fuente — `gpb_esperas.c` entra por el glob `apple/gpb/*.c`
   (493 fuentes en total con los otros frentes en paralelo).
   `ci-repo/` y manifiesto de orígenes: coordinador al final.

## Verificación local

- Arnés `audit/solucion-total/prueba-esperas.c` con dobles de Metal:
  27 comprobaciones OK (predicados con vuelta, consumidor antes que
  productor reordenado, WRITE en vuelo, ADD hasta aterrizar,
  WAIT_SYNC sin cercar/GL/aparcado, misma cola en orden, sumisión
  partida, gate CPU con señalador en otro hilo, tope con log,
  present/CPU-wait fuerzan, QueueWaitSync, lote de 70 piezas,
  señal+espera en la misma sumisión). También limpio con
  ASan/UBSan (sin fugas).
  `cc -Wall -Wextra -Werror -Iengine/apple/gpb audit/solucion-total/prueba-esperas.c engine/apple/gpb/gpb_esperas.c -lpthread`
- Sintaxis `cc -Wall -Wextra -Werror` del shim y del módulo; símbolos
  `esp_*` sin duplicados; indefinidos del shim solo `mtl_*` débiles,
  `g_sub_mu` y libc.
- Sin SDK Apple local: `nvn_record.c`/`nvn_texture.c`/`front_adaptador.m`
  no compilan aquí (plat.h exige Apple arm64); cambios pequeños y
  revisados a mano. La CI decide.

## Pendiente exacto

- CI macOS con todo integrado (compilación ObjC de
  `front_adaptador.m` con Metal, enlace, manifiesto/ci-repo del
  coordinador) y prueba en LiveContainer: juego con esperas entre
  colas (log `[peanuts-ios] esperas GPU…`, aparcadas/liberadas),
  Streets of Rage 4 o similar para DrawTexture con segundo pool,
  juego GL+NVN (Naruto) para la textura compartida.
- `exec_rest`/`sub_index` siguen no-op (lookahead perdido, solo
  rendimiento) y `tex_write_region` re-sube entero: fuera de este
  frente, ya declarados en la auditoría 100 pasadas.
- Captura/replay (`DM_NVN_CAPTURE`) sigue sin soportar esperas, como
  en ambos originales.

## Riesgos

- **Fences lógicos**: todo fence visible pasa a lógico. Si algún
  camino compara un fence físico viejo (acquire de present anterior
  a este cambio no existe en proceso; `pfence` ya es lógico) o
  `mtl_present` espera internamente por físico, el orden se mantiene
  porque present fuerza antes. Sync cercado en un segmento y esperado
  antes de reproducir el resto de su sumisión espera la sumisión
  entera (conservador, no incorrecto).
- **Aparcado y memoria**: las piezas aparcadas retienen records
  traducidos y punteros guest (syncs, palabras) hasta drenar; tope
  200 ms y válvulas acotan. Un juego que aparque mucho cada frame
  paga traducción retenida, no copias extra en el camino rápido.
- **Gate CPU**: espera en el hilo de sumisión con `g_sub_mu` tomado;
  solo para palabras aprendidas como CPU (la señal CPU no necesita el
  cerrojo). Si el productor era GPU y se aprendió mal, agota el tope
  una vez, veta la palabra y vuelve a aparcar.
- **Hilo poll**: reproduce bajo `g_sub_mu` fuera de la puerta de
  suspensión; pausado desde `gpb_drain` hasta el siguiente
  submit/present. Si la app pasa a segundo plano con aparcadas sin
  pasar por drain, el poll podría emitir GPU en background: el
  camino de suspensión existente llama a `gpb_drain`, que fuerza y
  pausa.
- **GL**: `dm_gl_retain_texture_2d` hace `tex_make` al consultar desc
  (builder) y otra vez al adoptar; formatos fuera de los 4 de
  `mtl_tex_init_gl` devuelven 0 en Initialize como nxnative.
