# Análisis predictivo del árbol solución total — tanda 37 (2026-12-27)

Orden de Sebastián 19:36 CET: «Analízalo», antes de que la CI
dictaminara. Cinco frentes en paralelo (Swift, C/ObjC, enlace,
workflow NativeAOT, project.yml), arreglos de raíz aplicados.
La CI #104 dictaminó durante el análisis y sus dos fallos están
incluidos abajo (§6).

## 1. Swift nuevo — 7 arreglos

- ConstructorJuego.swift: llamada opcional con espacio ambiguo;
  Sendable en Etapa/Estado/PermisoKit.
- FeedKits.swift: carrera real de doble resume en NWPathMonitor →
  respuesta única con NSLock; Sendable en Instantanea/Entrada.
- VentanaJuego.swift: static var desde callback @_cdecl →
  nonisolated(unsafe) declarado.
- TemaFormulario.swift: cadena de 8 modificadores partida (tanda 31).
- FormatoPncV2.swift: closure inmediata tipada.
- Task.sleep(nanoseconds:) deprecado → sleep(for:) ×2.
Verificado: bridging header completo, firmas dlsym exactas, espejo
PeticionC, APIs iOS 26 válidas, sin tipos duplicados.

## 2. C/ObjC nuevo — 3 arreglos

- ArranqueHost.c: nanosleep sin <time.h> (error probable en CI;
  glibc local lo escondía).
- ConstructorJuego.c: firma falsa de Py_InitializeFromConfig →
  espejo exacto de PyStatus.
- gpb_esperas.h: guarda extern "C" + assert portable C/C++.
Verificado: includes con orden real de búsqueda, declaraciones a
mano exactas, POSIX con _XOPEN_SOURCE=700+_DARWIN_C_SOURCE, sin
Mach inexistente en iPhone SDK, duplicados solo weak/strong
intencionados, compilación local limpia con stubs Darwin.

## 3. Enlace — el hallazgo grande

Con extracción normal de archivo estático, el enlazador tiraba en
silencio las TU que solo registran servicios por sección Mach-O:
fuera 18 archivos de tabla, ~920 entradas HLE/NVN perdidas
(nvn_record.c 221, hle_misc 137, hle_offline 127…), constructores
que nunca corrían y weak que tapaban al fuerte fuera (nube de
partidas muerta en silencio). Retenidos sin arreglo: 182/493.
Arreglo: -force_load de libPeanutsMotor.a (espejo de los
originales) + raíces -Wl,-u para 56 entradas de superficie.
Indefinidos reales escondidos por dead-strip, definidos de verdad:
vka_frame/vka_vertex_hook (front_adaptador.m) y thr_name_of
(hle_thread.c). Duplicados fuertes: cero. Frameworks completos.
Sospechosos solo-CI: ruta del force_load, supervivencia de
secciones de tabla (confirmar en linkmap, ~1.584 entradas),
indefinidos .m contra frameworks, tamaño de IPA (crecerá varios MB).

## 4. Workflow NativeAOT — fallo silencioso grave arreglado

- CRÍTICO: sparse-checkout sin packer/dmsh_xlate_android →
  tree-sha embebido distinto del árbol completo, rechazado en el
  iPhone sin que la CI lo viera. Añadido.
- Fallback del digest mentía (frase en tree.sha con código 0) →
  sin fallback + validación hex.
- Formas Static/Shared compartían obj/ sin limpiar → limpieza
  entre publishes como el build.sh original.
- Sonda enlazaba variantes excluyentes del runtime pack → selección
  correcta, bootstrapperdll.o directo, sort -V, ruta NuGet real.
- minos NativeAOT sin fijar (saldría 12.2/13.0) →
  AppleMinOSVersion=26.0 + asserts duros lipo/vtool en CI.
- Trim de SwshXlate.Main privado → DynamicDependency.
- Humo macOS no ejecutaba nada → ejecuta y verifica digests.
- Resumen/artefactos if: always(), persist-credentials: false,
  timeout 60→90. Job aislado (sin needs, continue-on-error).

## 5. project.yml — sincronizado, 3 riesgos latentes arreglados

Todas las fuentes nuevas en su target, recursos en bundle, bridging
correcto, HSP orden tanda 22, asserts coherentes. Arreglos en el
generador: DEC-1 fijada (DEPLOYMENT_POSTPROCESSING/STRIP = NO, el
assert de _pn_motor_sonda depende de la tabla de símbolos),
engine/apple/gpb en HEADER_SEARCH_PATHS, listas nominales → glob
por carpeta (una fuente nueva ya no queda fuera en silencio).
493 fuentes, --check verde.

## 6. CI #104 dictaminó durante el análisis

- Build: 1 error Swift, ConstructorJuego.swift:217 — @convention(c)
  con struct Swift PeticionC no representable en ObjC. (El parte
  inicial «Motor sin nvnRtPlegar» no consta en el log real.)
  Arreglo: FnEncolar con UnsafeRawPointer; patrón revisado en todo
  el Swift, era el único caso.
- dmsh-xlate-ios: NETSDK1147, falta workload
  mobile-librarybuilder-net10. Arreglo: paso dotnet workload
  restore antes de publicar; comentario «sin workload» corregido.

## Verificación de integración

Manifiesto regenerado 3.569 archivos/89 propios; ci-repo regenerado
156 archivos/7,49 MiB; simulación desde ci-repo: reunir 3.480 de
upstream + 89 propios verificados, --check OK, diff contra
engine/ vacío. Swift y Apple sin compilar
local: la próxima CI decide.

## Riesgos residuales

Ruta force_load y secciones de tabla (linkmap), layout PeticionC en
dispositivo, primera ejecución NativeAOT real (restore/ILC/sonda
estática), humo ctypes en macOS, SDK .NET flotante sin lock file,
prueba en el iPhone de Sebastián + veredicto sonda JIT/memoria.
