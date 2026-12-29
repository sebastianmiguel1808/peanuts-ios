// Game arguments added at run time: DM_GAME_ARGS_ADD's words, split at spaces, go after those of the command line or the game profile (main.c). The Android launcher passes
// an engine's own settings this way (profile key scene_arg: Star Fox's Viper engine takes -<cvar with '.' as '_'>=<value> for any of its settings).
#pragma once
#include <string.h>

// Appends the words of s (split in place at spaces and tabs) to argv[argc..max-1] and returns the new count; words past max are dropped. argv[max] stays free for a NULL.
static inline int game_args_add(char **argv, int argc, int max, char *s) {
    /* r31: a negative argc wrote before argv[0] and a NULL argv with
     * room crashed; the count is only ever appended to within range. */
    if (!argv || !s || argc < 0 || max < 0) return argc < 0 ? 0 : argc;
    if (argc > max) return max;
    for (char *t = strtok(s, " \t"); t && argc < max; t = strtok(NULL, " \t")) argv[argc++] = t;
    return argc;
}
