/* Prueba local de gpb_esperas con dobles de Metal (no entra en el motor).
 * cc -Wall -Wextra -Werror -Iengine/apple/gpb audit/solucion-total/prueba-esperas.c \
 *    engine/apple/gpb/gpb_esperas.c -lpthread -o /tmp/prueba-esperas && /tmp/prueba-esperas
 * Cada trozo lleva una etiqueta de 1 byte; el doble anota el orden de
 * reproducción, asigna fences físicos y completa cuando la prueba dice
 * (las señales aterrizan en la palabra al completar, como post_complete). */
#define _GNU_SOURCE
#include "gpb_esperas.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static char orden[256]; static size_t norden;
static uint64_t fisico_ultimo, fisico_completado, reloj_ns;
static int gl_esperas, logs;
static pthread_mutex_t mu = PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP;

static uint64_t rep(void *ctx, uint64_t serial, int origin, const esp_trozo *t, unsigned n) {
    (void)ctx; (void)serial; (void)origin;
    for (unsigned i = 0; i < n; i++)
        if (t[i].n) orden[norden++] = (char)t[i].p[0];
    orden[norden] = 0;
    return ++fisico_ultimo;
}
static uint64_t completado(void *c) { (void)c; return fisico_completado; }
static uint64_t ultimo(void *c) { (void)c; return fisico_ultimo; }
static int esperar_fisico(void *c, uint64_t f, uint64_t timeout, int acq) {
    (void)c; (void)acq;
    if (fisico_completado >= f) return 1;
    if (!timeout) return 0;
    fisico_completado = fisico_ultimo;   /* la GPU termina todo lo enviado */
    return fisico_completado >= f;
}
static int esperar_gl(void *c, uint64_t h, uint64_t timeout) {
    (void)c; (void)h; (void)timeout; gl_esperas++; return 1;
}
static uint64_t ahora(void *c) { (void)c; return reloj_ns; }
static void dormir(void *c, uint64_t ns) { (void)c; reloj_ns += ns; usleep(200); }
static void log_(void *c, const char *m) { (void)c; logs++; printf("  log: %s\n", m); }
static void lock_(void *c) { (void)c; pthread_mutex_lock(&mu); }
static void unlock_(void *c) { (void)c; pthread_mutex_unlock(&mu); }

static int fallos;
#define OK(nombre, cond) do { int _c = !!(cond); printf("%s %s\n", _c ? "ok  " : "FALLO", nombre); if (!_c) fallos++; } while (0)

static esp_pieza pieza(char tag) {
    esp_pieza p; memset(&p, 0, sizeof p);
    p.recs = malloc(8); p.recs[0] = (uint8_t)tag; memset(p.recs + 1, 0, 7); p.n = 8;
    return p;
}
static esp_pieza *envio1(esp_pieza p) { esp_pieza *a = malloc(sizeof *a); *a = p; return a; }
static void con_senal(esp_pieza *p, volatile uint32_t *w, uint32_t mode, uint32_t v) {
    p->senales = malloc(sizeof *p->senales); p->nsenales = 1;
    p->senales[0] = (esp_senal){w, mode, v};
}
static void con_espera_evento(esp_pieza *p, volatile uint32_t *w, uint32_t mode, uint32_t v) {
    p->espera_kind = ESP_ESPERA_EVENTO; p->word = w; p->mode = mode; p->value = v;
}

static volatile uint32_t palabra_gate;
static void *senalador(void *a) { (void)a; usleep(5000); palabra_gate = 7; return NULL; }

int main(void) {
    esp_backend b = {0};
    b.reproducir = rep; b.completado = completado; b.ultimo_fisico = ultimo;
    b.esperar_fisico = esperar_fisico; b.esperar_gl = esperar_gl;
    b.ahora_ns = ahora; b.dormir_ns = dormir; b.log = log_;
    b.lock = lock_; b.unlock = unlock_;
    esp_init(&b, 200ull * 1000000ull);

    /* predicados */
    OK("EQUAL exacto", esp_predicado(5, 0, 5) && !esp_predicado(6, 0, 5));
    OK("GEQUAL_WRAP con vuelta", esp_predicado(3, 1, 0xfffffff0u) && !esp_predicado(0xfffffff0u, 1, 3));

    /* 1. Consumidor antes que productor (Ocarina): aparca y se reordena */
    volatile uint32_t ev = 0;
    esp_pieza c = pieza('C'); con_espera_evento(&c, &ev, 0, 1);
    esp_sync sync_c = {0, 0, 0};
    c.syncs = malloc(sizeof *c.syncs); c.syncs[0] = &sync_c; c.nsyncs = 1;
    uint64_t log_c = esp_enviar(5, 0, envio1(c), 1);
    OK("consumidor aparcado, nada reproducido", norden == 0 && esp_hay_aparcadas());
    OK("sync pre-escrito con fence lógico", sync_c.fenced == 1 && sync_c.fence == log_c);
    OK("esperar_logico sondeo aparcado = 0", esp_esperar_logico(log_c, 0, 0) == 0);
    esp_pieza p = pieza('P'); con_senal(&p, &ev, 0, 1);
    uint64_t log_p = esp_enviar(1, 0, envio1(p), 1);
    OK("productor antes que consumidor", !strcmp(orden, "PC"));
    OK("fences lógicos en orden de envío", log_c < log_p && esp_ultimo_logico() == log_p);
    OK("sync sigue lógico tras reproducir", sync_c.fence == log_c);
    ev = 1; fisico_completado = fisico_ultimo;   /* aterriza la señal */
    OK("esperar_logico completado", esp_esperar_logico(log_c, 1000000, 0) == 1);

    /* 2. Espera que ya vale: sin aparcar, un lote */
    ev = 1;
    esp_pieza d = pieza('D'); con_espera_evento(&d, &ev, 1, 1);
    esp_enviar(5, 0, envio1(d), 1);
    OK("espera cumplida pasa directa", !strcmp(orden, "PCD") && !esp_hay_aparcadas());

    /* 3. Señal WRITE en vuelo: pasa encolada sin completar */
    volatile uint32_t ev2 = 0;
    esp_pieza p2 = pieza('E'); con_senal(&p2, &ev2, 0, 9);
    esp_enviar(1, 0, envio1(p2), 1);            /* físico sin completar */
    esp_pieza c2 = pieza('F'); con_espera_evento(&c2, &ev2, 0, 9);
    esp_enviar(5, 0, envio1(c2), 1);
    OK("WRITE en vuelo: consumidor detrás sin aparcar", !strcmp(orden, "PCDEF") && !esp_hay_aparcadas());

    /* 4. Señal ADD en vuelo: aparca hasta aterrizar */
    volatile uint32_t ev3 = 10;
    esp_pieza p3 = pieza('G'); con_senal(&p3, &ev3, 1, 5);
    esp_enviar(1, 0, envio1(p3), 1);
    esp_pieza c3 = pieza('H'); con_espera_evento(&c3, &ev3, 0, 15);
    esp_enviar(5, 0, envio1(c3), 1);
    OK("ADD en vuelo aparca", esp_hay_aparcadas() && !strchr(orden, 'H'));
    ev3 = 15; fisico_completado = fisico_ultimo;
    esp_drenar();
    OK("ADD aterrizada libera", strchr(orden, 'H') && !esp_hay_aparcadas());

    /* 5. WAIT_SYNC: sin cercar pasa; GL espera; cercado aparcado aparca */
    esp_pieza s1 = pieza('I'); s1.espera_kind = ESP_ESPERA_SYNC; s1.sync_fenced = 0;
    esp_enviar(2, 0, envio1(s1), 1);
    OK("WAIT_SYNC sin cercar pasa", strchr(orden, 'I'));
    esp_pieza s2 = pieza('J'); s2.espera_kind = ESP_ESPERA_SYNC; s2.sync_fenced = 3; s2.sync_fence = 42;
    esp_enviar(2, 0, envio1(s2), 1);
    OK("WAIT_SYNC GL espera al fence GL", gl_esperas == 1 && strchr(orden, 'J'));
    volatile uint32_t ev4 = 0;
    esp_pieza a1 = pieza('K'); con_espera_evento(&a1, &ev4, 0, 1);
    uint64_t log_k = esp_enviar(3, 0, envio1(a1), 1);
    esp_pieza s3 = pieza('L'); s3.espera_kind = ESP_ESPERA_SYNC; s3.sync_fenced = 1; s3.sync_fence = log_k;
    esp_enviar(4, 0, envio1(s3), 1);
    OK("WAIT_SYNC de aparcado aparca", !strchr(orden, 'K') && !strchr(orden, 'L'));
    ev4 = 1; esp_senal_cpu();
    OK("liberación en orden K antes que L", strstr(orden, "KL") != NULL);

    /* 6. Misma cola: detrás de la aparcada aunque su espera valga */
    volatile uint32_t ev5 = 0;
    esp_pieza m1 = pieza('M'); con_espera_evento(&m1, &ev5, 0, 1);
    esp_enviar(6, 0, envio1(m1), 1);
    esp_enviar(6, 0, envio1(pieza('N')), 1);
    OK("misma cola respeta orden", !strchr(orden, 'N'));
    ev5 = 1; esp_drenar();
    OK("misma cola drena en orden", strstr(orden, "MN") != NULL);

    /* 7. Sumisión partida: A corre, B espera al productor */
    volatile uint32_t ev6 = 0;
    esp_pieza *dos = malloc(2 * sizeof *dos);
    dos[0] = pieza('A');
    dos[1] = pieza('B'); con_espera_evento(&dos[1], &ev6, 0, 1);
    size_t antes = norden;
    esp_enviar(7, 0, dos, 2);
    OK("parte previa corre, resto aparca", norden == antes + 1 && orden[norden - 1] == 'A');
    esp_pieza p6 = pieza('Q'); con_senal(&p6, &ev6, 0, 1);
    esp_enviar(1, 0, envio1(p6), 1);
    OK("productor y luego continuación", strstr(orden, "AQB") != NULL);

    /* 8. Gate CPU aprendida: dos liberaciones por memoria, la 3ª espera en CPU */
    palabra_gate = 0;
    for (int i = 0; i < 2; i++) {
        esp_pieza g = pieza('g'); con_espera_evento(&g, &palabra_gate, 0, (uint32_t)(i + 1));
        esp_enviar(8, 0, envio1(g), 1);
        palabra_gate = (uint32_t)(i + 1);
        esp_senal_cpu();
    }
    palabra_gate = 0;
    pthread_t th; pthread_create(&th, NULL, senalador, NULL);
    esp_pieza g3 = pieza('G'); con_espera_evento(&g3, &palabra_gate, 0, 7);
    esp_enviar(8, 0, envio1(g3), 1);
    pthread_join(th, NULL);
    esp_stats st; esp_stats_get(&st);
    OK("gate CPU espera y sigue sin aparcar", st.gates == 1 && !esp_hay_aparcadas() && strchr(orden, 'G'));

    /* 9. Tope de aparcado: válvula con log */
    volatile uint32_t ev7 = 0;
    esp_pieza t1 = pieza('T'); con_espera_evento(&t1, &ev7, 0, 1);
    esp_enviar(9, 0, envio1(t1), 1);
    reloj_ns += 201ull * 1000000ull;
    int logs_antes = logs;
    esp_poll();
    OK("tope libera pasada con log", strchr(orden, 'T') && logs > logs_antes && !esp_hay_aparcadas());

    /* 10. Present fuerza; espera CPU de fence aparcado fuerza */
    volatile uint32_t ev8 = 0;
    esp_pieza u1 = pieza('U'); con_espera_evento(&u1, &ev8, 0, 1);
    esp_enviar(10, 0, envio1(u1), 1);
    esp_forzar(ESP_FORZAR_PRESENT);
    OK("present fuerza aparcadas", strchr(orden, 'U') && !esp_hay_aparcadas());
    volatile uint32_t ev9 = 0;
    esp_pieza v1 = pieza('V'); con_espera_evento(&v1, &ev9, 0, 1);
    uint64_t log_v = esp_enviar(11, 0, envio1(v1), 1);
    OK("esperar fence aparcado fuerza y espera", esp_esperar_logico(log_v, 1000000000ull, 0) == 1 && strchr(orden, 'V'));

    /* 11. QueueWaitSync sobre aparcado: la cola espera detrás */
    volatile uint32_t ev10 = 0;
    esp_pieza w1 = pieza('W'); con_espera_evento(&w1, &ev10, 0, 1);
    uint64_t log_w = esp_enviar(12, 0, envio1(w1), 1);
    esp_espera_cola(13, log_w);
    esp_enviar(13, 0, envio1(pieza('X')), 1);
    OK("QueueWaitSync aparca la cola", !strchr(orden, 'X'));
    ev10 = 1; esp_drenar();
    OK("QueueWaitSync libera tras productor", strstr(orden, "WX") != NULL);

    /* 12. Lote de más de 64 piezas: ninguna se pierde */
    {
        esp_pieza *muchas = malloc(70 * sizeof *muchas);
        for (int i = 0; i < 70; i++) muchas[i] = pieza('z');
        size_t antes_z = norden;
        esp_enviar(20, 0, muchas, 70);
        OK("70 piezas reproducidas", norden == antes_z + 70);
    }
    /* 13. Señal y espera en la misma sumisión: pasa encolada tras partir */
    {
        volatile uint32_t ev11 = 0;
        esp_pieza *dos2 = malloc(2 * sizeof *dos2);
        dos2[0] = pieza('s'); con_senal(&dos2[0], &ev11, 0, 3);
        dos2[1] = pieza('r'); con_espera_evento(&dos2[1], &ev11, 0, 3);
        esp_enviar(21, 0, dos2, 2);
        OK("señal+espera misma sumisión sin aparcar", strstr(orden, "sr") != NULL && !esp_hay_aparcadas());
    }

    esp_stats_get(&st);
    printf("orden=%s envios=%llu aparcadas=%llu liberadas=%llu gates=%llu forzadas_present=%llu timeout=%llu cpu=%llu\n",
           orden, (unsigned long long)st.envios, (unsigned long long)st.aparcadas,
           (unsigned long long)st.liberadas, (unsigned long long)st.gates,
           (unsigned long long)st.forzadas[ESP_FORZAR_PRESENT],
           (unsigned long long)st.forzadas[ESP_FORZAR_TIMEOUT],
           (unsigned long long)st.forzadas[ESP_FORZAR_CPU_WAIT]);
    printf(fallos ? "FALLOS: %d\n" : "TODO OK\n", fallos);
    return fallos != 0;
}
