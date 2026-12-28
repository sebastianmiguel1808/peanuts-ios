# Paridad con el original — tanda 42 (2026-12-28)

Orden de Sebastián: «Analiza y revisa, recuerda que tiene que ser
idéntica osea prácticamente el original peanuts native pero para
iOS» + «Y que funcione bien». Auditoría en tres frentes (UI,
funcionamiento real, formatos/motor) contra upstream v0.2.3-1,
sin repetir lo declarado en corrige-todo.md. Regla: idéntico al
original, UI en español; solo adaptaciones forzadas por iOS
(Metal, panel companion en una pantalla, selectores iOS,
LiveContainer). Nada subido a GitHub (CI en curso).

## Verificado idéntico (con script/grep)

| Pantalla/función | Estado |
|---|---|
| Catálogo de juegos | Idéntico: 282/282 titleID, nombres y versiones exactos vs `games/*/game.tsv` |
| Interruptores DM_* (datos) | Idéntico: 662/662 filas, orden y campos = fuentes upstream |
| amiibo DB / Mii CharInfo / database.bin | Idéntico (932 filas; 46 campos; 6 Miis; MAX 100) |
| `.pnk` librería Rust, root_keys, EPOCH | Idéntico byte a byte |
| Companion runtime 25, validación .dsmod | Idéntico |
| Motor copiado | Idéntico salvo ~35 archivos host/gfx/nvn (adaptación forzada) |
| Temas, biblioteca 5 vistas, página juego 12 áreas, ajustes 10 secciones | Idéntico en estructura (tandas 1-4) |

## Divergencias corregidas en esta tanda

| Pantalla/función | Corrección |
|---|---|
| Construir → Listo → Jugar | Listo si pack.tsv+main.patched.bin en Documents/packs (antes solo .nup en carpeta: nunca listo); estado del constructor sincronizado con biblioteca; RomFS desde fila `romfs` de pack.tsv/romfs.txt resuelta; seed/programs/shader_map solo si existen |
| profile.bin | pack_ios conserva `profiles/<id>.profile.bin/.seed/.programs` y `kit.tsv` del kit y los escribe en el pack (antes se tiraban y ArranqueHost lo exige: ningún build arrancaba); pack.tsv con rewrite_key/chain/variant; romfs.txt escrito |
| Partidas por usuario | DM_SAVE base + DM_USER/DM_USERS; viva en `saves/<id>_user_<uid>` como el motor; migración por copia sin pisar |
| Copia/restaurar partidas | Reales: copia recursiva con registro, restaurar con copia previa automática y staging; importar fuera de DM_SAVE (`importadas/`) |
| Escaneo | Raíz ilegible = error en español y biblioteca intacta; huérfanas conservadas con ajustes (antes un fallo borraba todo) |
| Persistencia | `.bak` se carga si el principal falla; guardar antes de arrancar; ultimoJugado al arrancar |
| Cola de construcción | Accesos de seguridad por trabajo (Construir todo ya no se pisa); dedup mismo juego; kit local importado se usa al construir |
| Defaults | directoNSP off, trucos off, movimiento 50 %, opacidad táctil 45 %, nitidez 0.25, instanciados off, overlay Completo, experiencia suave on, sonido otras apps off, aviso sonido on/3 s/4 a la vez/centro arriba, companion junto off, rotación Horizontal, acento Cian, fps global 60 |
| Modo consola global | «El de cada juego» por defecto (antes Sobremesa forzada) |
| Idioma consola | Idioma del teléfono por defecto + 18 códigos upstream con mapeo completo |
| Escala resolución | Pasos exactos 0.5/0.75/1/1.25/1.5/2 (fuera 1.75) |
| Límite fps | 15/20/30/40/45/60/90/120 en global, juego y en juego |
| Interruptores avanzados | Opciones `etiqueta=valor` y rangos parseados (antes se guardaba el literal corrupto); fuera PN_/NX*; scope=game fuera del global; áreas/etiquetas en español, sin significado inglés crudo |
| env.txt | PN_AMIIBO solo =1 y antes del jugador; se leen Documents/Peanuts/env.txt y env-<titleID>.txt en orden original en todos los arranques/construcciones |
| Frame generation | Apagado por juego gana al global |
| Etiquetas Xbox | DM_XBOX_LABELS emitido (lector real) |
| Trucos | Parser como Cheats.java: master {Nombre}, duplicados #2, tope 256 KiB; DM_CHEATS emitido con fusionado .enabled |
| Usuarios | Máximo 8, primer usuario no borrable, confirmación al borrar usuario/Mii, foto solo si escritura OK |
| Peanuts Local | Fuera toggles inventados; compatibilidad con build real de pack.tsv; botón Salir de la sala |
| Biblioteca | Orden por defecto Último jugado con desempate A-Z; filtros Todos/Construyendo/Listos/Falta construir/Sin perfil; Continuar = 1 tarjeta |
| Textos en inglés | Pantalla compañera, Superposición, Juego enlazado, ID de título, Obtener mods, Kits de mods, Nivel/falta |
| Catálogo | Untitled Goose Game sin versión de pantalla registrada: versiones [] (antes [''] mostraba «la probada es .») |

## Adaptado forzado por iOS (declarado en pantalla)

Metal en vez de Vulkan/Turnip/SGSR/FSR (MetalFX), companion como
panel en el juego, selectores de archivos iOS, LiveContainer+JIT,
sin °C/W fingidos, Online apagado (también en Android), BGTask
puede no correr en LiveContainer.

## Pendiente declarado (no fingido)

- CI de esta tanda y prueba en iPhone: Swift sin compilar en esta
  VM; la CI decide (10 análisis por fallo).
- Actualización/DLC: se muestran pero aún no se construyen ni se
  montan en AOC; declararlo en página si sigue así tras CI.
- Feed de kits: listar sí, descargar/instalar desde feed aún sin
  botón; kit local importado ya se usa al construir.
- Editor táctil: disposición aún no llega al front real (solo
  vista previa); nota en menú rápido, falta aviso en el editor.
- Tiempo jugado acumulado: ultimoJugado sí; segundos de sesión
  aún no se acumulan.
- Pestaña Peanuts en juego y orden/condicionalidad de pestañas,
  temas (orden/Winter/Clásico adaptativo), personalizado completo,
  CRT 6 modos, DRS por rango, hora/fecha concretas, pop-ups y
  Smooth completos, ajustes de sala, Mii editor por pestañas:
  divergencias de UI conocidas, sin corregir en esta tanda por
  riesgo de romper compilación sin CI; quedan listadas aquí.
- 453 DM_* sin lector iOS, skins .pnc de imágenes, render Mii 3D,
  recetas mod kit, módulo companion Android: como en corrige-todo.
- Migración: elección expresa anterior de modo consola global y
  frame generation por juego se pierde (pasa a «sigue al
  perfil/global», defecto upstream); resto de ajustes intacto.
