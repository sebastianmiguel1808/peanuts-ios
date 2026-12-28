# Paridad con el original — segunda auditoría (2026-12-28)

Orden de Sebastián: «Vuelve a hacer otro análisis». Más a fondo que
paridad-original.md, sin repetir lo corregido allí. Primero los
pendientes declarados, luego barrido de divergencias nuevas
(comportamiento, defaults, textos, errores, botones muertos).
Regla: idéntico a Peanuts Native v0.2.3-1, UI en español, solo
adaptaciones forzadas por iOS. Nada subido a GitHub.

## Pendientes de la primera auditoría: cerrados en código

| Pendiente | Estado |
|---|---|
| Actualización/DLC construir/montar | Corregido: constructor pasa todas las entradas (base+actualización+DLC) a la importación, pack_ios reimporta con huella y escribe aoc.txt, Escaneo agrupa DLC por cuenta real (antes base mal calculada: DLC quedaba suelto), Ventana monta DM_AOC_DIR como Pack.aocLinks, resuelve nsp:base\|actualización y prod.keys solo si el directo lo necesita, DLC ausente se salta nombrándolo. Harness con importador falso OK |
| Descarga de kits desde feed | Corregido: botón Descargar e instalar/Actualizar con permiso antes de tocar la red, HTTPS+SHA-256, firma Ed25519 y anti-rollback ya existentes, tier 2 solo tras segundo sí explícito, instalación atómica a kits-instalados/<titleID>, registro para el constructor. Nada automático |
| Editor táctil al front real | Corregido: disposición guardada se dibuja y se toca en juego (multitáctil UIKit, grab del original), inyecta bits nn::hid por fuente externa nueva en DmGamepad (OR botones, eje más deflectado), esconde pad fijo, se oculta con mando físico, Home/Capture del launcher. Declarado en editor: skin de imágenes, turbo/macro .pnc, deslizar entre botones |
| Segundos de sesión | Corregido: TiempoJugado tick 0,5 s app activa, paso máx 5 s, persiste cada 15 s/al parar/resignar, última sesión y último jugado, textos PlayTime/PlayLedger exactos, pausa del menú de sesión no cuenta, hook también desde biblioteca |
| Temas orden/Winter/Clásico/personalizado | Corregido: orden Themes.ALL, Clásico adaptativo día/noche exacto, Invierno oculto hasta desbloquear (zip peanuts-unlock.txt verificado SHA-256), personalizado + fondo con atenuación mínima 4,6:1. Declarado: imagen de fondo/paneles/exportar tema |
| CRT 6 modos | Corregido modelo/pickers/emisión DM_VK_CRT en orden settingsEnv. Declarado en pantalla: present Metal aún no lo lee |
| DRS por rango | Corregido: 100/80/70/60/50/40/30 % a 100 %, defecto 40 %, emisión DM_DRS=<mín>,100 |
| Hora/fecha concretas | Corregido: TimeOfDay validada, DM_TIME, fuera presets y selector por juego inventado |
| Pop-ups/Smooth | Corregido modelo/UI/muestra y SmoothItems con sus 3 partes. Declarado: dibujo de pop-ups sobre el juego y que Smooth oculte de verdad |
| Ajustes de sala | Corregido: fuera nombre/máximo inventados, sala «Sala de <tu nombre>», nombre editable |
| Mii editor por pestañas | Corregido: Pelo/Ojos/Boca/Cejas/Nariz/Cara/Extras/Cuerpo con sus campos |
| Pestaña Peanuts en juego | Corregido: orden Peanuts, Rendimiento, Pantalla, [Trucos], [Mods], [amiibo], [Jugadores], Controles, Ajustes; condicionalidad como ModsPanel.opening |

## Divergencias nuevas encontradas y corregidas

- **Mods del jugador nunca se aplicaban** (texto prometía que sí):
  ahora se escenifican por orden y se emiten DM_ROMFS_OVERLAY /
  DM_SDCARD_OVERLAY (primera carpeta gana); exefs binario, parches
  .ips/.pchtxt (DM_EXEFS_PATCHES sin lector en constructor), romfs
  de DLC y trucos de mod declarados en pantalla; zip >512 MiB
  rechazado con motivo.
- **Trucos «en vivo» falsos**: sincroniza archivo siempre e intenta
  puente real nxhost_cheat_set; solo dice «en vivo» si el motor
  acepta, si no «desde el próximo arranque».
- **Local**: unión armada caduca a los 2 min y es por título (antes
  persistía para siempre y valía para cualquier juego),
  DM_COOP_INTERNET=0 y DM_COOP_ROOM= emitidos, unión incompatible
  bloqueada con motivo, expulsar con resultado.
- **Companion**: fuera picker «Qué muestra» inventado,
  PN_COMPANION=off al apagar, instalado leído de disco, Quitar
  veraz comprobado en disco.
- **Biblioteca**: orden persistente y agrupado por defecto, filtros
  disjuntos y chips como HomeFilters, Continuar = último listo,
  marca Nuevo <14 días, búsqueda solo por nombre con limpiar,
  rail de letras ≥24 A-Z, huérfanos ocultos con toggle y quitar
  de la biblioteca, subcarpetas ilegibles avisadas, title ID 04…
  aceptado, errores de selector no silenciosos, localizedDescription
  crudo sustituido por español accionable en biblioteca/importar.
- **Ajustes sin lector**: declarados «sin efecto en iOS» en su fila
  (solo mientras carga, construir de noche, ignorar PC, directo
  NSP/XCI, nitidez, CRT companion, núcleos rápidos, aprender
  shaders, escala >1x, companion junto, rotación, pantalla
  encendida, sonidos de menú, avisos emergentes, beta, experiencia
  suave, sonido otras apps, vista desarrollador, kits_next,
  companions_auto, amiiboWhen, panelTamano, tamaño/texto menú).
- **Overlay**: Personalizado también en global, píldora Completo
  real declarada, tamaño de imagen en pasos 50–100 % de 5 en 5,
  Rellenar no ofrecido sin plan de aspecto.
- **Kits**: filas kits_next (on) y companions_auto (off) como el
  original, datos móviles como puerta declarada de ambos.
- **Usuarios**: nombre limpio 32 bytes, contador x de 10, vacío y
  duplicados rechazados, 8 colores exactos del original.
- **amiibo**: selector amiiboWhen (Sugerir/Solo pestaña/Colocar el
  último), foto verificada byte a byte antes de marcarla.
- **Inglés visible**: title ID → ID del juego, create ID → ID de
  creación, Home/Capture → Inicio/Captura del mando.
- Error de sintaxis preexistente en resumenVerificacion corregido.

## Pendiente declarado (no fingido)

- CI y prueba en iPhone de todo lo anterior: Swift/ObjC sin
  compilar en esta VM; la CI decide (10 análisis por fallo).
- Elección de actualización antigua o excluir un DLC (FileChoice):
  entra la más nueva y todos, como el directo del original.
- DLC/actualización sueltos junto a .nup/carpeta que no los
  incluyó no se montan; escaneo por nombre, no por contenido
  (nximport_probe); PaginaJuego aún dice «Base: No encontrado» si
  solo hay .nup/actualización aunque ya se puede construir, y su
  texto de Controles dice que el host no lee la disposición (ya
  falso tras el puente táctil).
- Kit fixes instalado/registrado pero ningún juego lo consume;
  constructor consume el .pnk del feed como kit local sin firmar;
  sincronizar feed con instaladosJSON="[]"; sin progreso en bytes
  ni aviso de kit experimental (KitStage.asks).
- Táctil: skin de imágenes, turbo/macro/interruptor .pnc, deslizar
  entre botones sin levantar, toque corto en stick flotante,
  ocultar tras no tocar sin botón ojo.
- CRT sin lector en present Metal; pop-ups sin dibujo en juego;
  Smooth sin ocultar de verdad; tema personalizado sin imagen de
  fondo/paneles/exportar; aviso «X esta vez, Y en total» al volver.
- Píldora overlay en juego aún se oculta entera con mostrarFps
  apagado y Completo enseña frametime/FG; panel real sin
  panelTamano; filas muertas del menú rápido sin declaración en
  EnJuego (sí en Ajustes globales).
- Partidas: sin exportar zip verificado ni borrar viva con backup,
  importación sin validación completa, restauración no atómica,
  backup sin manifiesto (P1 del barrido, no tocado por riesgo).
- Controles táctiles: defaults/rangos/tri-estado Auto-Sí-No,
  invertir X, touch beside, rejilla y espaciados por orientación
  aún divergen; página del juego: idioma por juego ES/EN/FR/JA,
  aspecto siempre ofrecido, sensibilidad continua, temporización
  GPU Bool, avanzados sin emisión, Etiquetas Xbox eliminada
  upstream y falta DM_PAD_LABELLED.
- Migraciones que se pierden al defecto del original: Bool de
  DRS/CRT/Smooth, presets de hora, botón menú rápido inventado
  lee como «Ambos», Amarillo/Naranja leen Ámbar/Óxido.
- 453 DM_* sin lector iOS, skins .pnc de imágenes, render Mii 3D,
  recetas mod kit, módulo companion Android: como en corrige-todo.

## Verificación

- Manifiesto regenerado: 3.571 archivos (98 propios, 3.473
  upstream); propios nuevos/modificados DmGamepad.m y DmLayout.h.
- ci-repo regenerado: 188 archivos, 8,57 MiB.
- Simulación desde ci-repo: reunir 3.473 + 98 propios, --check OK,
  diff -qr engine vacío (SIM_OK).
- pack_ios.py py_compile y harness AOC OK; lógica pura (tiempo,
  DRS/CRT, fecha, blend, zip desbloqueo, pestañas, chips, letra,
  regex 04, <14 días) simulada en Python OK.
- Nada subido a GitHub.
