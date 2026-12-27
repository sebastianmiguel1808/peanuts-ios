# Protocolo de prueba en LiveContainer — paso a paso (para Sebastián)

> **Antes de empezar, la verdad:** la sonda JIT/memoria está escrita en el
> puente (`engine/puente/PeanutsMotor.c:234`), pero **hoy ningún botón de la
> app la llama**: `PuenteMotor.sonda()` (`ios/PeanutsIOS/PuenteMotor.swift:46`)
> no tiene ningún llamante en la UI. Hasta que se cablee el botón (paso 0 de
> `05-integracion.md`), en el iPhone **no hay forma de ejecutarla** y este
> protocolo no puede dar veredicto. No es culpa tuya ni de LiveContainer:
> falta un botón. En cuanto la IPA nueva lo traiga, sigue esto tal cual.

## Qué vas a comprobar (y qué no)

- ✅ Que la app abre en LiveContainer, el setup y la biblioteca funcionan.
- ✅ Si tu iPhone + LiveContainer + SideInstaller dejan ejecutar código JIT
  (sin eso no hay juego que arranque) y cuánta memoria libre te queda.
- ❌ Todavía **no** se juega: el arranque del host no está cableado, así que
  «Construir»/«Jugar» deben responder con el aviso honesto en español, no
  abrir ningún juego. Si fingieran que sí, eso sería un error a reportar.

## Preparación (2 minutos)

1. Instala la IPA nueva de la tanda 35 en **LiveContainer** (como siempre;
   no hace falta liberar ningún hueco de apps).
2. Si LiveContainer te ofrece activar **JIT** para esta app, déjalo
   activado, como lo tienes con SideInstaller. Apunta cómo lo tienes:
   JIT sí/no — ese dato va en el informe (abajo).
3. Cierra las apps pesadas que tengas abiertas (juegos, vídeos) para que la
   memoria medida sea la realista, no la de un iPhone saturado.
4. Ten a mano una captura de pantalla: con **botón lateral + subir volumen**.

## Paso 1 — ¿Abre la app?

1. Abre **Peanuts Native** dentro de LiveContainer.
2. **Deberías ver:** si es la primera vez, el asistente de configuración
   (4 pasos: acceso a archivos, claves, firmware, carpeta de juegos);
   si ya lo hiciste, las pestañas **Biblioteca / Importar / Ajustes**.
   El icono debe ser el cacahuete sobre fondo crema, no un icono genérico.
3. Puedes saltar el asistente con «Saltar la configuración» o «Más tarde»:
   para esta prueba **no necesitas elegir claves, firmware ni juegos**.
4. **Si se cierra sola al abrir:** no reintentes diez veces. Haz captura de
   lo que se vea, apunta la hora exacta y pasa al apartado «Si algo falla».
   Ese cierre ya es el resultado de la prueba.

## Paso 2 — La sonda JIT/memoria (cuando el botón exista)

1. Ve a la pestaña **Ajustes**.
2. Entra en la sección **Ayuda**.
3. Toca **«Comprobación de preparación»**.
   - **Deberías ver** un aviso con: claves sí/faltan, firmware sí/falta,
     carpeta elegida/sin elegir, nº de juegos y
     «Motor: Motor enlazado, arranque aún no cableado».
   - Haz captura de ese aviso.
4. Toca el botón de la sonda (nombre previsto: **«Sonda JIT y memoria»**,
   en la misma sección Ayuda; si en tu IPA no aparece, la IPA es anterior
   al cableado: dilo y no sigas buscando, no está escondido en otro sitio).
   - **Deberías ver** una línea parecida a:
     `JIT ejecutable: sí; alias RW: sí; memoria disponible: XXXX MiB; huella física: XX MiB`
   - Haz captura. **Esa línea es el veredicto importante de toda la prueba.**
5. Toca la sonda **una segunda vez** y captura también: los dos valores de
   memoria deben parecerse (si el segundo cae mucho, también es un dato).

### Cómo leer el veredicto

| Lo que dice | Qué significa | Qué hacemos después |
|---|---|---|
| `JIT ejecutable: sí; alias RW: sí` | LiveContainer/SideInstaller dan JIT de verdad. La puerta principal está abierta. | Cablear el arranque del host. |
| `JIT ejecutable: no` + «mprotect RX denegado» | Sin JIT ejecutable con la configuración actual. Ningún juego arrancará así. | Revisar cómo está activado el JIT en LiveContainer/SideInstaller antes de tocar código. |
| `JIT ejecutable: sí; alias RW: no` | Hay JIT pero no alias escribible: los trucos/cheats de código y parte del cargador se quedan sin vía. | Diseñar el fallback (parar hilos y toggling) antes del arranque. |
| Memoria disponible muy por debajo de ~3.500 MiB | Margen estrecho: el pool del juego solo ya pide 3.285 MiB. | Medir con GetMoreRam sobre LiveContainer; FC 27 puede no caber. |
| La app se cierra al tocar la sonda | La sonda no pudo interceptarlo (p. ej. SIGKILL de firma). También es un «no» al JIT, pero de los que matan. | Reportarlo tal cual, con la hora; no repetirlo. |

## Paso 3 — Biblioteca y escaneo (solo si quieres, 3 minutos)

1. Pestaña **Importar** → «Elegir carpeta de juegos» y elige tu carpeta.
2. **Deberías ver** el escaneo y, en **Biblioteca**, tus juegos con
   carátula, nombre y versión. Apunta si falta alguno o sale duplicado.
3. Abre la página de un juego y toca **Construir** o **Jugar**:
   **debería salir el aviso honesto** de que el arranque aún no está
   cableado. Eso hoy es lo correcto, no un fallo.

## Paso 4 — Pasarme el resultado (esto es lo que necesito)

En **Ajustes → Ayuda → «Compartir registro»** comparte el texto y pégamelo
en el chat, junto con:

1. Captura del aviso de «Comprobación de preparación».
2. Captura (o el texto copiado) de la línea de la sonda, las dos veces.
3. Una frase: «JIT en LiveContainer: activado / desactivado / no sé».
4. Si algo se cerró: qué tocaste justo antes y la hora exacta.

El registro compartido solo lleva la versión, el nº de juegos, el estado
del motor y el registro del puente (incluida la línea de la sonda cuando
se ejecuta). **No lleva tus claves, ni tus juegos, ni rutas de tus
archivos.** No compartas nunca tu `prod.keys` ni archivos del juego para
esta prueba: no hacen falta.

## Si algo falla

- **No abre / se cierra al instante:** captura + hora. Si LiveContainer
  deja ver el registro de la app, compártelo también. No borres la app
  antes de pasármelo (borrarla se lleva el registro).
- **Abre pero la biblioteca sale vacía tras elegir carpeta:** apunta qué
  carpeta elegiste (solo el nombre) y cuántos juegos esperabas.
- **Un botón no hace nada o un ajuste no cambia nada:** apúntalo con el
  nombre exacto del botón/ajuste; hay ~25 ajustes guardados aún sin efecto
  conocidos (pasada 38) y quiero distinguir los ya sabidos de los nuevos.
- **La sonda dice «no»:** no toques ajustes de iOS a ciegas; pásame la
  línea completa y lo miramos juntos paso a paso.
