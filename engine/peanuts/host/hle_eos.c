// The offline Epic Online Services stand-in (eos_standin.h): on for every game whose modules include the EOS SDK (loader.c eos_sdk_in_modules: a refused online-SDK row in
// nro.tsv, or an NRO that exports EOS_Platform_Create), DM_EOS_STANDIN=0 keeps such a game on the refused-load path (RegisterModuleInfo and LoadModule fail, every EOS_* import a
// stub that returns 0), DM_EOS_STANDIN=1 turns it on whatever the modules. Its calls arrive through the unimplemented-import stubs (hle.c unimpl_c): an EOS_* import no module
// defines is a named stub, and with the stand-in on that stub answers from here. nn::ro's side (LoadModule of the SDK succeeding without loading it, LookupModuleSymbol giving the
// same stubs) is in hle_ro.c. One log line names each stood-in call, with its answer, the first time it is called; the first completions a Tick calls are logged too
#include "hle.h"
#include "eos_standin.h"
#include <stdatomic.h>

static pthread_mutex_t g_eos_mu = PTHREAD_MUTEX_INITIALIZER;
static eos_state g_eos;

int eos_standin_on(void) {
    /* r91: plain statics raced between guest threads (ro and the stubs
     * ask at once): torn env, the log line twice or never. */
    static _Atomic int env = -2, logged;
    int ev = atomic_load_explicit(&env, memory_order_relaxed);
    if (ev == -2) { const char *e = getenv("DM_EOS_STANDIN"); ev = e && *e ? atoi(e) == 1 : -1; atomic_store_explicit(&env, ev, memory_order_relaxed); }
    int on = ev >= 0 ? ev : eos_sdk_in_modules();
    if (!atomic_exchange_explicit(&logged, 1, memory_order_relaxed)) {
        int env = ev;
        if (env >= 0) LOG("EOS stand-in %s (DM_EOS_STANDIN=%d)%s", on ? "on" : "off", env, on ? ": EOS_* calls get offline answers" : ": an EOS SDK the game ships is refused, as before");
        else if (on) LOG("EOS stand-in on: the game's modules include the Epic Online Services SDK, its EOS_* calls get offline answers (DM_EOS_STANDIN=0 refuses the SDK instead)");
    }
    return on;
}

uint64_t eos_standin_call(const char *name, const uint64_t *regs, int first) {
    pthread_mutex_lock(&g_eos_mu);
    unsigned full = g_eos.exhausted;
    eos_answer a = eos_standin_answer(name, regs, &g_eos);
    full = !full && g_eos.exhausted;   // the first refusal for want of a local object
    pthread_mutex_unlock(&g_eos_mu);
    if (!name) name = "(null)";   // r91: the answer handles a null name, the log lines did not
    if (first) LOG("EOS stand-in: %s → %#llx, %s", name, (unsigned long long)a.value, a.what);
    if (full) LOG("[RED] EOS stand-in: %s: all %d local objects (searches, modifications, file transfers) are in use, the game released none of them; refused (first case)", name, EOS_MAX_OBJ);
    if (a.nrun) {   // the delegates are the game's code: called outside the lock, since they may call the SDK again
        static _Atomic int shown;   // r91: Tick on two platforms raced the counter
        for (unsigned i = 0; i < a.nrun && atomic_fetch_add_explicit(&shown, 1, memory_order_relaxed) < 16; i++)
            LOG("EOS stand-in: %s calls %s's completion with %s", name, a.run[i].name, eos_result_name((uint32_t)a.run[i].res));
        eos_standin_deliver(a.run, a.nrun);
    }
    return a.value;
}
