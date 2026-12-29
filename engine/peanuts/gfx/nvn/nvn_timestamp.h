// NVN counter timestamps are 614.4 MHz ticks (384 ticks per 625 ns), not the CPU's 19.2 MHz system counter.
// Keep the guest clock's epoch in both directions. Wide products avoid overflow on long host uptimes.
#pragma once
#include <stdint.h>

/* r32: the quotient can pass 2^64 and the cast wrapped it to a small
 * time (the live copy; r31 fixed only the apple one). Saturate. */
static inline uint64_t nvn_timestamp_from_ns(uint64_t ns) { __uint128_t v = (__uint128_t)ns * 384 / 625; return v > UINT64_MAX ? UINT64_MAX : (uint64_t)v; }
static inline uint64_t nvn_timestamp_to_ns(uint64_t ticks) { __uint128_t v = (__uint128_t)ticks * 625 / 384; return v > UINT64_MAX ? UINT64_MAX : (uint64_t)v; }
