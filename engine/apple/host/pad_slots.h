/* Unión de los dos pad_slots.h (tanda 30, CI #69): el de Peanuts
 * (peanuts/host: pressed, pad_slot_first/fill/back/swap para el
 * launcher Android) y el de nxnative (dm/host: pad_slot_take_lowest
 * para DM_PAD_PRESS_TO_JOIN, que usa DmGamepad.m). DmGamepad.m
 * incluye "pad_slots.h" y ganaba el de Peanuts por orden de
 * búsqueda (apple/host va antes que peanuts/host), sin
 * take_lowest: 2 errores en CI #69. Este incluye el de Peanuts y
 * añade solo lo de nxnative, idéntico al original salvo pressed[p]
 * = 0, el invariante del struct de Peanuts (take/free lo limpian;
 * sin esto el slot reusado heredaba la hora de pulsación del
 * anterior y pad_slot_fill podría elegirlo como el último en
 * pulsar). No viajan pad_slot_ready/hold_until_release/reset ni
 * held[] de nxnative: DmGamepad.m no los usa. */
#pragma once
#include "../../peanuts/host/pad_slots.h"

// DM_PAD_PRESS_TO_JOIN=1 (front_mac.m, DmGamepad.m): a controller takes the lowest free slot at its first button press, whatever slot its name held before
static int pad_slot_take_lowest(pad_slots *s, const void *owner, const char *name) {
    int p = pad_slot_of(s, owner); if (p >= 0 || !owner) return p;
    for (int i = 0; i < DM_PLAYERS; i++) if (!s->owner[i]) { s->owner[i] = owner; snprintf(s->last[i], sizeof s->last[i], "%s", name ? name : ""); s->pressed[i] = 0; return i; }
    return -1;
}
