/* Prueba de la preparación sin arrancar el motor ni necesitar UIKit.
 * Se ejecuta en una carpeta temporal vacía desde test_port_ios.py. */
#include <assert.h>
#include "ArranqueHost.c"

static int precargas;
void dm_host_preload_start(int argc, char **argv) {
    assert(argc == 2 && !strcmp(argv[1], "pack"));
    ++precargas;
}
void dm_host_preload_wait(void) {}
int peanuts_host_main(int argc, char **argv) { (void)argc; (void)argv; abort(); }
void *front_ios_root(void) { return NULL; }
void front_ios_focus_event(int evento) { (void)evento; }
void front_ios_audio_session(void) {}
int front_screen_max_fps(void) { return 60; }
void dm_host_shutdown(const char *why) { (void)why; abort(); }

static void escribir(const char *ruta, const char *texto) {
    FILE *f = fopen(ruta, "wb");
    assert(f && fputs(texto, f) >= 0);
    assert(!fclose(f));
}

int main(void) {
    const char *tsv = "pack/pack.tsv";
    assert(!mkdir("pack", 0700));
    assert(!mkdir("romfs", 0700));
    escribir("perfil", "perfil");
    pn_arranque_params_t p = {
        .title_id = "0100123456789001", .directorio_pack = "pack",
        .romfs = "romfs", .ruta_perfil = "perfil", .directorio_msl = "pack/msl",
        .ruta_programas = "pack/programs.bin",
    };
    char error[512];
    pn_pack_tsv_t filas;
    assert(!mkfifo(tsv, 0600));
    assert(!leer_pack_tsv("pack", &filas));  // no esperar a un escritor
    assert(!unlink(tsv));
    escribir(tsv, "target\tios\n");
    assert(pn_arranque_preparar(&p, error, sizeof error) == PN_ARRANQUE_FALTA_ARCHIVO);
    assert(!mkdir("pack/60", 0700));
    escribir("pack/60/main.patched.bin", "ok");
    p.env_txt = "DM_PATCH_VARIANT=60\r\n";
    assert(pack_tiene_main(&p));
    p.env_txt = "DM_PATCH_VARIANT=60\nDM_PATCH_VARIANT=\n";
    assert(!pack_tiene_main(&p));
    escribir("pack/main.patched.bin", "ok");
    escribir(tsv, "sin metadatos\n");
    assert(!leer_pack_tsv("pack", &filas));
    assert(!truncate(tsv, (1 << 20) + 1));
    assert(!leer_pack_tsv("pack", &filas));
    escribir(tsv, "target=android\n");
    assert(pn_arranque_preparar(&p, error, sizeof error) == PN_ARRANQUE_ARGUMENTO_INVALIDO);
    escribir(tsv, "title_id\t0100123456789002\n");
    assert(pn_arranque_preparar(&p, error, sizeof error) == PN_ARRANQUE_ARGUMENTO_INVALIDO);
    escribir(tsv, "target\tios\nshaders\tshaders/spv-abcdef123456\nchain\t000000000000\n");
    assert(leer_pack_tsv("pack", &filas));
    char ruta[256];
    assert(!ruta_spv("pack", &filas, ruta, sizeof ruta));
    escribir(tsv, "target\tios\nshaders\tshaders/spv-../mal\n");
    assert(leer_pack_tsv("pack", &filas));
    assert(!ruta_spv("pack", &filas, ruta, sizeof ruta));
    escribir(tsv, "target\tios\r\ntitle_id\t0100123456789001\r\n"
                  "shaders\tshaders/spv-abcdef123456\r\nchain\tabcdef123456\r\n"
                  "msl\tmsl/b-" DMSH_CHAIN "\r\nprogram\t1\r\nromfs\tromfs\r\n"
                  "romfs_program\t1\tromfs\r\n");
    assert(pn_arranque_preparar(&p, error, sizeof error) == PN_ARRANQUE_FALTA_ARCHIVO);
    assert(!precargas);
    assert(leer_pack_tsv("pack", &filas));
    assert(filas.programa == 1 && filas.n_filas == 1);
    escribir("pack/base.nup", "base");
    assert(resolver_spec_programa(&filas, "base.nup:base/romfs", "romfs",
                                  "pack", ruta, sizeof ruta));
    assert(!strcmp(ruta, "pack/base.nup:base/romfs"));
    assert(!resolver_spec_programa(&filas, "../base.nup:base/romfs", "romfs",
                                   "pack", ruta, sizeof ruta));
    assert(!mkdir("pack/shaders", 0700));
    assert(!mkdir("pack/shaders/spv-abcdef123456", 0700));
    escribir("pack/shaders/spv-abcdef123456/clave.spv", "prueba");
    escribir("pack/mapa", "mapa");
    {   /* legacy válido: 1 registro de 64 B. r27 valida el
         * formato exacto de DM_PROFILE_PROGRAMS (PNTPGRP3 o
         * legacy múltiplo de 64); los 9 B de antes ya no fijan
         * el env y el test espera que sí. */
        FILE *f = fopen("pack/programs.bin", "wb");
        unsigned char registro[64] = {0};
        assert(f && fwrite(registro, 1, sizeof registro, f)
                    == sizeof registro);
        assert(!fclose(f));
    }
    p.ruta_mapa_shaders = "pack/mapa";
    p.env_txt = "DM_USERS=cuenta-de-prueba\nDM_USER=id-de-prueba\n"
                "PN_SPV_DIR=incorrecto\nDM_PROFILE_PROGRAMS=incorrecto\n"
                "DM_ROMFS_PROGRAM_0=base\nDM_FPS_LIMIT=60\nDM_FPS_LIMIT=\n";
    assert(pn_arranque_preparar(&p, error, sizeof error) == PN_ARRANQUE_OK);
    assert(!strcmp(getenv("PN_SPV_DIR"), "pack/shaders/spv-abcdef123456"));
    assert(!strcmp(getenv("DM_PROFILE_PROGRAMS"), "pack/programs.bin"));
    assert(!strcmp(getenv("DM_ROMFS_PROGRAM_1"), "romfs"));
    assert(!strcmp(getenv("DM_ROMFS_PROGRAM_0"), "base"));
    assert(!getenv("DM_FPS_LIMIT"));
    assert(pn_arranque_preparar(&p, error, sizeof error) == PN_ARRANQUE_YA_PREPARADO);
    assert(precargas == 1);
    return 0;
}
