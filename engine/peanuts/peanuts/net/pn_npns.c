// npns:u, the console's push notifications, online (PN_ONLINE=1), as a host session of upstream's hle_sf.c (sf_new_session, its sf_serve). Animal
// Crossing: New Horizons links its own client of npns and connects to
// it once it is online, after its first requests to the island services; upstream refuses every service it does not serve (sm's 0xe15, "not registered"), and
// the game aborts on that (nn::diag abort at main+0x598bc8, 3.0.3).
//
// Nextendo Network has no push server, so this is a console whose push channel never delivers anything: listening succeeds, Receive answers 0x69a (nothing to
// receive, which ends the game's read loop; any other failure aborts it, as ACNHRecomp found), and the receive and state-change events never fire. Any other
// command succeeds with zeroed output (hle_sf.c logs each the first time). Without pushes, the game sees changes to its friends only when it reads them again.
// Every other service name goes to upstream's answer, unchanged.
#include "pn_net.h"
#include <string.h>

#define WHY "online (engine/peanuts/net): npns:u, push notifications that never arrive"

static Result npns_serve(sf_req *r) {   // a host session of hle_sf.c's (sf_new_session)
    if (!r) return RES_FAIL;   // r35
    switch (r->cmd) {
    case 3: case 4: return (3u << 9) | 154u;                          // Receive, ReceiveRaw: 0x69a, nothing to receive
    case 5: case 7: r->copy = hle_new_event(NULL); return r->copy ? RES_OK : RES_FAIL;     // GetReceiveEvent, GetStateChangeEvent: an event never signaled (r20: saturación)
    default: return RES_OK;                                           // ListenAll, ListenTo, ..., and the session's close (SF_CLOSE): accepted
    }
}

PN_FORCE("_ZN2nn2sf4hipc20ConnectToHipcServiceEPNS_3svc6HandleEPKc", WHY, Result, pn_sf_Connect, uint32_t *out, const char *name) {
    if (name && out && !strcmp(name, "npns:u")) {   // r35: strncmp(...,8) read past the NUL of an exact "npns:u"; out unchecked
        *out = sf_new_session("npns:u", npns_serve);
        if (!*out) return RES_FAIL;   // r86: a full session table answered RES_OK with handle 0, unlike hle_sf.c's own connect
        LOG("online: npns:u → host session %#x (push notifications that never arrive)", *out);
        return RES_OK;
    }
    Result (*up)(uint32_t *, const char *) = (Result (*)(uint32_t *, const char *))pn_upstream("_ZN2nn2sf4hipc20ConnectToHipcServiceEPNS_3svc6HandleEPKc");
    return up ? up(out, name) : RES_FAIL;   // r35: calling a missing upstream through NULL
}
