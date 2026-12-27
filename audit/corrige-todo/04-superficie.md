# Corrige todo — 5b Documents/BGTask + 8 barrido final de superficie

Fecha: 2026-12-27. Frente: solo 5b (Documents/FileSharing packs/saves +
BGTask feed kits) y 8 (barrido superficie Swift vs
`audit/menu-inventario.md`, original 0.2.3-1 en `upstream/peanuts-native`,
`VERSION` = 0.2.3). Regla aplicada: lo que mentía o no hacía nada →
corregido, o declarado en pantalla con el motivo exacto. No se ha
subido nada ni regenerado `ci-repo/`.

## 5b. Documents / FileSharing (packs y saves visibles)

Estado encontrado: `Info.plist` ya traía `UIFileSharingEnabled` y
`LSSupportsOpeningDocumentsInPlace` en `true`, pero packs y saves
vivían en Application Support (`peanuts/packs`, `peanuts/saves`):
invisibles en Archivos. Corregido:

- `RutasJuego.visible` = `Documents/Peanuts/`; `pack(titleID:)` →
  `Documents/Peanuts/packs/<title ID>`, nuevo `saves(titleID:)` →
  `Documents/Peanuts/saves/<title ID>` (`VentanaJuego.swift`). Lo
  interno (trabajo, temp, logs, home, root, aoc) sigue en
  Application Support.
- `RutasJuego.prepararCarpetasVisibles()`: crea `packs/` y `saves/`,
  deja `LEEME.txt` y migra lo de tandas anteriores moviendo cada
  title ID solo si el destino no existe; si ya existe, lo viejo se
  queda intacto y se devuelve aviso (nunca se pisa nada del jugador).
  Se llama al arrancar la app, al preparar el juego y al construir.
- Arranque del host: `directorio_guardado` ahora es
  `Documents/Peanuts/saves/<title ID>`.
- Constructor: el pack se escribe en `Documents/Peanuts/packs/…`
  (solo cambia el destino; la lógica del packer no se tocó —
  coordinación con el frente packer/backend).
- Partidas: importar copia de verdad a
  `saves/<title ID>/importadas/<usuario>/` (sin pisar nombres),
  registra y avisa con la ruta; si la copia falla, lo dice y el
  registro queda marcado «solo registro». Fuera el toggle muerto
  «Carpeta propia para partidas» (en Partidas y en Ajustes ›
  Biblioteca): ahora se muestra la ruta real en Archivos y se declara
  que elegir otra carpeta externa con selector aún no está.
- Área Archivos del juego: ruta del pack y de las partidas,
  «Exportar pack» comparte la carpeta real si existe (si no, dice que
  aún no hay pack), e «Importar pack…» declara el motivo exacto: se
  trae la carpeta a Archivos a mano; importar .zip desde la app con
  la comprobación título/versión del original aún no está y sin ella
  no se pisa un pack existente.

En LiveContainer, Documents es la carpeta de documentos de la app
invitada: visible en Archivos si LiveContainer la expone así; eso lo
verifica Sebastián en el dispositivo (no se promete más).

## 5b. BGTask del feed de kits

Estado encontrado: `FeedKits.swift` declaraba que sin BGTask en
Info.plist solo se comprobaba al abrir. Corregido, manteniendo el
contrato (apagado hasta el sí del jugador, HTTPS, Ed25519,
anti-rollback, SHA-256 sin instalar; nada de eso se tocó):

- `Info.plist`: `BGTaskSchedulerPermittedIdentifiers` =
  `dev.peanuts.ios.kits-feed` y `UIBackgroundModes` = `fetch`.
- `FeedKits.registrarTareaFondo()` se llama en `PeanutsIOSApp.init()`
  (antes de terminar el lanzamiento, como exige BGTaskScheduler);
  registrar no descarga nada.
- `FeedKits.programarTareaFondo()`: solo con permiso y modo ≠ «solo
  al construir»; `BGAppRefreshTaskRequest` con
  `earliestBeginDate` ≈ última búsqueda + 24 h (mínimo +1 h). Se
  programa al dar el sí, al pasar a segundo plano y desde el propio
  handler (la siguiente queda pedida aunque esta falle). Al apagar
  el permiso (o «ahora no») se cancela lo pendiente.
- Handler: `comprobarSiToca()` (permiso + 24 h + Wi-Fi salvo datos
  móviles, igual que al abrir), `expirationHandler` cancela el
  trabajo y `setTaskCompleted(success:)` con el resultado real.
- Declarado en Ajustes › App: en segundo plano si iOS lo permite
  (BGTask; en LiveContainer puede no correr) y al abrir si toca.
- Workflow: único cambio, un paso «Verificar Info.plist (BGTask del
  feed + Archivos)» antes de empaquetar el IPA que exige en el
  `.app` construido el identificador BGTask, `fetch`,
  `UIFileSharingEnabled` y `LSSupportsOpeningDocumentsInPlace`.
  Diff guardado en `audit/corrige-todo/workflow-bgtask.patch` y
  aplicado a `.github/workflows/ios.yml`.

## 8. RetroArch / ARMSX2 / skins `.pnc`: ¿los trae el original?

Sí, los tres, en 0.2.3-1 (evidencia upstream):

- RetroArch: `app/src/main/java/dev/peanuts/touch/OverlayImport.java`
  (188 líneas), leído por `Pnc.read` (`Pnc.java:290`).
- ARMSX2: `touch/Armsx2Import.java` (129 líneas), `Pnc.java:304`.
- Skins: `touch/SkinZip.java` (339), `app/TouchSkins.java` (215),
  `app/Skins.java` (80), dibujo en `app/ControlsPainter.java`; el
  `.pnc` v2 guarda skins bajo `skins/<carpeta>/`.

Estado iOS encontrado: `.pnc` v2/v1 sí (`FormatoPncV2.swift`, skins
leídas pero declaradas «queda fuera» al importar); RetroArch/ARMSX2
solo declarados en un comentario, no en pantalla. Corregido:

- Nuevo `ImportarMandos.swift`: convierte overlay RetroArch (.cfg
  normalizado, overlay con más botones conocidos, direcciones →
  cruceta sobre su área, combinados `a|b` → botón combinado, lo sin
  botón Switch listado) y perfil ARMSX2 (.touch.json, mapa
  PlayStation→Switch del original, `on`/`size`, hold/turbo y
  disposición vertical listados como fuera). Control ausente =
  oculto en su sitio por defecto, como el original. Cableado en el
  editor táctil antes del lector `.pnc`; botón y texto actualizados.
- Skins de imágenes: declarado en pantalla en el editor («aún no se
  instala ni se dibuja; si importas un .pnc con skin se te avisa y
  no se guarda; Plano/Negrita sí mandan»). Implementar instalación/
  dibujo de skins queda para el frente de controles/overlay.

## 8. Barrido pantalla → veredicto

| Pantalla (Swift) | Vs inventario original | Veredicto |
|---|---|---|
| Configuración inicial (`ConfiguracionInicialView`) | §1 setup 5 pasos | Corregido: el paso 4 prometía varias carpetas («añade cada sitio») y solo se guarda una → declarado en pantalla (una carpeta; actualizaciones/DLC dentro). Resto real (selectores, bookmarks, «Más tarde», paso kits off hasta el sí). |
| Biblioteca (`BibliotecaView`, 5 vistas) | §2 Home | Corregido: tocar un juego listo/construir y «Construir todo» llamaban al puente stub (`PuenteMotor.lanzar/construir`) mientras la página del juego ya arranca/construye de verdad → ahora Jugar prepara el host y presenta `VentanaJuegoView`, Construir encola en `ConstructorJuego`, y «Construir todo» encola cada pendiente con perfil contando saltados (sin perfil / versión no probada) con motivo. Vistas/filtros/orden/buscador/letra/pellizco reales. |
| Importar (`ImportarView`) | §7 importar | Real: carpeta+escaneo, kit `.pnk` copiado y verificado con tier/missing. Sin mentiras. |
| Página de juego + 12 áreas (`JuegoView`, `Area*`) | §3 | Corregido: Online decía «en Android funciona con Nextendo» → apagado también en Android (Nextendo cerró, proveedor desactivado desde 0.2.0; README upstream). Declarado en pantalla que Gráficos/Opciones/Controles/Avanzado se guardan pero el host aún no los lee al jugar (salvo amiibo/DM_ por env.txt). Área Archivos: pack/saves reales en Documents (ver 5b). Sin perfil: solo Partidas+Almacenamiento, como el original. |
| Ajustes 10 secciones + buscador (`AjustesView`) | §4 | Corregido: toggle muerto de carpeta de partidas fuera, rutas Documents mostradas; nota Online corregida; declarado que idioma/hora de consola, botón de menú rápido y companion se guardan sin mandar aún sobre el juego real; nota del feed con BGTask/LiveContainer. Driver = fila Metal honesta; temas/vista/vibración/movimiento reales; avisos/sonidos/beta/extras ya declarados «se guarda». |
| Menú en el juego / rápido / overlay (`VistaPreviaEnJuegoView`, `MenuRapidoView`) | §5 | Declaración corregida: «Jugar llega con el motor» → el juego real se abre con Jugar; esto es vista previa y lo dice. Cifras «—» sin inventar, temperatura = estado térmico. (Frente DM_/overlay: solo texto, ver coordinación.) |
| Companion panel | §6 | Declarado: instalar registra archivo+bookmark; checksum/ejecutar llega con el runtime; panel en vista previa. Sin fingir segunda pantalla. |
| Construir / kits (`VistaConstructorJuego`, feed) | §7 | Real según capacidades del binario; pack a Documents (5b); feed con BGTask (5b). Cola/nocturno/cargando declarados «se aplicarán». |
| Mods y trucos (`ModsJuegoView`) | §8 | Real el registro/orden/interruptores/exportar trucos; declarado que aplicar/construir mods de código y catálogo Get mods/mod kits aún no están. (Frente mods: sin cambios.) |
| Partidas (`PartidasJuegoView`) | §9 | Corregido (5b): importar copia a Documents/saves; ruta real mostrada; restaurar/copiar a otro usuario = registro declarado (aplicar sobre la partida viva es del motor); copia en caliente declarada. |
| Usuarios / Miis / ¿Quién juega? | §10 | Real crear/editar/foto/color; Mii importar = registro declarado (rasgos desde firmware aún no). (Frente Mii: sin cambios.) |
| amiibo (colección y área) | §10 | Declarado: base offline completa aún no; virtual sin NFC fingido. (Frente amiibo: sin cambios.) |
| Editor táctil (`EditorTactilView`) | §11 | Corregido: RetroArch/ARMSX2 implementados; skins de imágenes declaradas en pantalla. Editor/.pnc v2/v1 reales. Asignación de mando físico declarada «llega con el mando». |
| Local / Online (`LocalView`, `AreaOnline`) | §12 | Online corregido a apagado también en Android. Local: sala preparada = registro declarado; búsqueda Bonjour/UDP declarada aún no. (Frente Local: solo texto Online.) |
| Ayuda / sonda / Acerca de / catálogo | §13 | Real: comprobaciones con estado del puente, sonda JIT/memoria, compartir registro, catálogo con buscador. Actualización = aviso honesto sin autoactualización fingida; cuenta peanuts-native.dev declarada aún no, nada se envía. |
| Interruptores DM_ (`InterruptoresView`) | §4 Advanced | Ya declarado en pantalla («todavía no cambia el juego» / env.txt). No tocado (otro frente). |
| Temas (`Tema.swift`) | §13 | Reales en la UI; el juego/menús no cambian con el tema, como el original. |

## Coordinación (notas para otros frentes)

- Packer/backend: solo cambió el destino del pack a
  `Documents/Peanuts/packs/<title ID>` en
  `ConstructorJuego.construir(juego:tienda:)` y la ruta de saves del
  arranque. Si el backend asume Application Support, que lea
  `RutasJuego.pack/saves`.
- DM_/overlay, amiibo/Mii/mods/companion/Local: sin cambios de
  lógica; solo declaraciones en pantalla que el barrido exigía
  (texto Online en `EnJuego.swift`/`Local.swift`, nota de vista
  previa en `EnJuego.swift`, nota DM_ en área Avanzado). Skins de
  imágenes quedan para el frente de controles/overlay.
- `carpetaSavesPropia` sigue en el modelo (compatibilidad JSON) pero
  ya no tiene toggle: no hace nada y ya no se ofrece.
- Nuevo archivo `ImportarMandos.swift`: entra solo por el glob de
  fuentes de `ios/project.yml` (path `PeanutsIOS`); no hace falta
  regenerar el proyecto por esto, pero sí al regenerar `ci-repo/`
  (no hecho, por orden).

## Verificación

- `Info.plist` parseado: FileSharing + OpeningDocumentsInPlace +
  BGTask `dev.peanuts.ios.kits-feed` + `fetch`, todo `true`/presente.
- Sin `PuenteMotor.lanzar/construir` en la superficie (grep limpio);
  sin «En Android funciona con Nextendo» en ningún Swift.
- Balance de llaves/paréntesis por archivo OK (salvo falso positivo
  del regex en `FeedKits.swift` por interpolaciones). No hay
  toolchain Swift en esta VM: la compilación la verifica CI.
