# Kits `.pnk` en CI macOS: pasos exactos (para quien edita el workflow)

Esta pieza no toca `.github/workflows/ios.yml` ni `ios/project.yml`. Esto es
lo que hay que añadir, en este orden, para que `libpeanuts_kits.a` compile
en el runner macOS y quede enlazada en `PeanutsMotor`. Hasta que se haga,
la app compila igual y `KitsPnk` responde `no_enlazado` sin fingir nada.

## 1. Workflow (`.github/workflows/ios.yml`), antes de xcodegen

Añadir tras el paso de comprobación del puente y antes de «Herramientas»:

```yaml
      - name: Comprobar kits .pnk
        run: |
          test -f engine/kits/Cargo.toml
          test -f engine/kits/include/PeanutsKits.h
          test -f engine/kits/ios-pack-ffi/src/ffi.rs
          test -f engine/kits/trust/root_keys.toml
          test -f ios/PeanutsIOS/KitsPnk.swift
      - name: Tests Rust de kits (host)
        working-directory: engine/kits
        # rust-toolchain.toml fija el canal del original (1.100.1) y los
        # targets Apple; rustup lo instala en esta primera llamada.
        # Las dependencias salen de vendor/ (offline): no se descarga
        # ningún crate, solo el toolchain si el runner no lo trae.
        run: cargo test --locked
      - name: Compilar libpeanuts_kits.a (iPhone)
        working-directory: engine/kits
        env:
          IPHONEOS_DEPLOYMENT_TARGET: "26.0"
        run: |
          rustup target add aarch64-apple-ios
          cargo build --locked --release --target aarch64-apple-ios -p ios-pack-ffi
          test -f target/aarch64-apple-ios/release/libpeanuts_kits.a
          nm -gU target/aarch64-apple-ios/release/libpeanuts_kits.a | grep -E ' _pnk_(version|verificar|instalar|liberar)$'
```

Notas:

- Si `rustup` no puede obtener el canal fijado (`1.100.1`, el mismo pin
  que trae el original en su `crates/rust-toolchain.toml`), eso es un
  bloqueo a reportar, no un motivo para cambiar el canal en silencio.
- `cargo test --locked` corre en el host del runner (macOS arm64): prueba
  la lógica y la C ABI, no el target iOS. La compilación para
  `aarch64-apple-ios` es el paso siguiente; el simulador
  (`aarch64-apple-ios-sim`) solo hace falta si algún día se compila para
  simulador, hoy el IPA es `iphoneos`.
- Caché opcional: `engine/kits/target` con clave sobre
  `engine/kits/Cargo.lock`. Sin caché también funciona, tarda más.

## 2. Proyecto (`ios/project.yml`), target `PeanutsMotor`

En `settings.base` de `PeanutsMotor`, añadir la ruta de la cabecera y el
enlace forzado de la `.a`:

```yaml
        HEADER_SEARCH_PATHS: $(SRCROOT)/../engine/puente $(SRCROOT)/../engine/kits/include $(SRCROOT)/../engine/peanuts/host $(SRCROOT)/../engine/peanuts/gfx/nvn $(SRCROOT)/../engine/apple/gfx/nvn
        OTHER_LDFLAGS: -force_load $(SRCROOT)/../engine/kits/target/aarch64-apple-ios/release/libpeanuts_kits.a
```

`-force_load` es obligatorio, no un adorno: `KitsPnk.swift` busca los
símbolos `pnk_*` con `dlsym` en runtime (para que la app compile y diga la
verdad antes de este enlace), así que no hay referencias estáticas que
retengan los objetos de la `.a` y el enlazador los tiraría sin forzarlo.

## 3. Bridging header (`ios/PeanutsIOS/PeanutsIOS-Bridging-Header.h`)

Añadir una línea (con el `HEADER_SEARCH_PATHS` del paso 2 también en el
target `PeanutsIOS`, que hoy solo busca en `engine/puente`):

```objc
#import "PeanutsKits.h"
```

Para el puente Swift actual no es imprescindible (usa `dlsym`), pero deja
la C ABI visible para cualquier código C/Swift que la llame directamente y
documenta la frontera en el mismo sitio que `PeanutsMotor.h`. Si se añade
el import sin la ruta de búsqueda en `PeanutsIOS`, la app deja de
compilar: las dos cosas van juntas o ninguna.

## 4. Verificación tras enlazar

1. CI verde con los pasos 1-2 (y 3 si se hace).
2. En el iPhone (LiveContainer): `KitsPnk.enlazado == true` y
   `KitsPnk.version` devuelve la versión del workspace (`0.1.0` hoy).
3. `KitsPnk.caracteristicas()` lista `gfx.metal` y `companion.panel`, y
   no lista Vulkan/Turnip/LSFG.
4. Con un `.pnk` real importado a mano por el jugador:
   `verificar` -> ficha con nivel de confianza y `missing`;
   `instalar` solo tras su «sí» si es tier 2. Sin descargar nada en
   ningún paso de esta verificación.
