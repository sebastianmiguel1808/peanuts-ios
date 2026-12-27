#ifndef PACKER_BACKEND_H
#define PACKER_BACKEND_H

#include "ConstructorJuego.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Backend real de las 6 etapas del constructor (frente packer):
/// kit/reescribir/encontrar/shaders/terminar corren tools/pack_ios.py
/// en el CPython 3.14 embebido (en proceso, sin fork ni exec, como
/// dm_pack.c del original en Android) e importar llama al importador
/// C del original (nximport: claves, fuentes del firmware, modo
/// directo NSP/XCI o .nup). Se registra solo al cargar el motor
/// (constructor + -force_load); pn_packer_registrar() es idempotente
/// y queda como raíz de enlace para Swift/diagnóstico.
///
/// Nada finge: sin Python enlazado, sin tools.zip en el bundle o sin
/// traductor, la etapa correspondiente para el build con el motivo
/// en español. pn_constructor_capacidades() sigue diciendo la verdad
/// por símbolos débiles (importador/traductor/Python/backend).
PN_CONSTRUCTOR_API void pn_packer_registrar(void);

#ifdef __cplusplus
}
#endif

#endif /* PACKER_BACKEND_H */
