# Solución total — «soluciona todo, todo de todo» (2026-12-27)

Orden de Sebastián 19:06 CET sobre el informe de 100 pasadas (tanda 35,
CI #97 verde, IPA 5,47 MB entregada). Cinco frentes en paralelo,
integrados en el árbol fuente. **Nada subido a GitHub desde aquí: la
subida la lanza el padre.** Detalle por frente en
`audit/solucion-total/01..05-*.md`.

## Qué quedó hecho

1. **Arranque real del host** (`01-arranque-host.md`): VentanaJuego
   presenta el DmRootVC real de front_ios (la CAMetalLayer que el
   backend usa), ArranqueHost valida pack/perfil/RomFS en español,
   aplica env.txt del jugador al final, tira claves online, protege
   rutas del launcher, hilo host 64 MiB → `peanuts_host_main`, un
   juego por proceso como los originales. Pausa segundo plano real vía
   eventos de foco, thermal/Low Power al log, vsync 120 solo si el
   perfil lo pide. Jugar en PaginaJuego prepara y presenta; si falta
   algo dice el motivo exacto.
2. **Construcción en el iPhone** (`02-construccion-iphone.md`):
   ConstructorJuego C+Swift integrado (6 etapas en español como
   BuildSteps, cola, permiso de kit antes de escribir, cancelación,
   error veraz sin backend), área Construir real en PaginaJuego,
   proyecto NativeAOT ios-arm64 del traductor C# (mismo Program.cs) y
   job CI separado `dmsh-xlate-ios` que no bloquea la IPA.
3. **Gráficos** (`03-graficos.md`): OP_WAIT_EVENT/OP_WAIT_SYNC reales
   por reordenado en el shim (MTLSharedEvent bloquearía al productor),
   arnés 27/27 con ASan/UBSan; DrawTexture sin doble suma de bases;
   textura GL adoptada vía mtl_tex_init_gl, `nvn_gl_tex_desc` real.
4. **Superficie** (`04-superficie.md`): botón «Sonda JIT y memoria»
   en Ajustes→Ayuda (bloqueante del frente 5: no tenía llamante);
   pnamiibo/pnforce leídos con plat_table en Mach-O (antes tabla vacía
   en silencio); setup fiel bienvenida+5 pasos; temas en los 20
   Form/List; 17 toggles mudos vivos o declarados; .pnc zip v2 fiel
   (lee v1+v2, escribe v2); feed de kits apagado hasta el sí del
   jugador, HTTPS, firma Ed25519, anti-rollback, descarga con SHA-256
   sin instalar.
5. **Integración** (`05-integracion.md`,
   `05-protocolo-prueba.md`): inventario maestro, strip decidido
   (mantener símbolos, coste medido ~0,9 MB de IPA), seguridad con
   evidencia, protocolo de prueba paso a paso para Sebastián.

Coordinación: manifiesto regenerado **3.569 archivos / 89 propios**,
`--check` OK; ci-repo regenerado **154 archivos, 7,47 MiB**;
simulación desde ci-repo en /tmp: reunir + `--check` OK y
`diff -qr` contra engine/ vacío. Assert CI nuevo: `_pn_motor_sonda`,
`_pn_constructor_encolar`, `_pn_constructor_estado_json` presentes en
el binario final o la CI cae.

## Qué queda y por qué

- **Solo Sebastián**: prueba en su iPhone (¿abre?) y veredicto sonda
  JIT/memoria con la IPA que salga de este árbol. Protocolo en
  `05-protocolo-prueba.md`.
- **Primera CI de este árbol**: Swift nuevo (~miles de líneas) y C/ObjC
  Apple no compilan en esta máquina; al referenciarse ArranqueHost el
  dead-strip deja de tirar el motor y pueden salir indefinidos/
  duplicados escondidos. Regla: 10 análisis por fallo.
- **Packer completo**: falta CPython 3.14 embebido + tools.zip +
  capstone5/lz4/zbic estáticos, backend de 6 etapas + pack_ios.py, y
  enlazar el traductor NativeAOT en PeanutsMotor tras ver el job CI.
  Sin pack en `packs/<titleID>/` Jugar dice qué falta (veraz).
- **Decisiones**: Documents expuesto por FileSharing antes de crear
  packs/saves; BGTask del feed (Info.plist); overlay EnJuego sobre la
  ventana real; conversión RetroArch/ARMSX2 y skins .pnc no portadas.
- Nada de esto promete fps ni fechas: lo decide el dispositivo.
