/*
 * Front iOS de Peanuts: valores por defecto veraces de front.h mientras la
 * vista del juego no esté fundida en la app biblioteca. El front real de
 * nxnative (front_ios.m, copiado junto a este archivo) aporta CAMetalLayer,
 * táctil, GameController, teclado software y ciclo de vida; enlazarlo exige
 * reconciliar su main/escena con la app SwiftUI, paso de CI macOS.
 * GPL-3.0 como el conjunto.
 */
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include "../../peanuts/host/front.h"

static CAMetalLayer *g_capa;
CAMetalLayer *pn_front_capa_metal(void) { return g_capa; }
void pn_front_fijar_capa_metal(CAMetalLayer *capa) { g_capa = capa; }

void front_run(void (*guest)(void)) {
    /* Sin vista de juego fundida aún: el guest correría sin ventana.
     * Se declara y no se finge una ventana que no existe. */
    NSLog(@"[peanuts-ios] front_run sin vista de juego: guest no lanzado");
    (void)guest;
}
int front_text_input(const char *title, const char *sub, const char *guide,
                     const char *initial, int max_chars, char *out, int out_cap) {
    (void)title; (void)sub; (void)guide; (void)initial; (void)max_chars;
    if (out && out_cap > 0) out[0] = 0;
    return -1; /* sin caja de texto enlazada: el llamante usa su fallback */
}
int front_user_select(const char *const *names, const int *offered, int n, int def) {
    (void)names; (void)offered; (void)n; (void)def;
    return -2; /* sin selector: el host toma el preseleccionado */
}
int front_controller_support(const void *arg, int *count) {
    (void)arg; if (count) *count = 0;
    return -2; /* sin pantalla de unión: mandos ya conectados */
}
void front_save_failed(int err) {
    NSLog(@"[peanuts-ios] partida no guardada (errno %d)", err);
}
