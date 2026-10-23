// The generator's random numbers: Prng from LingDong's index.html (<script id="PRNG">), which replaces Math.random.
#ifndef PRNG_H
#define PRNG_H

// Prng.hash(x) for a string seed: base64 of JSON.stringify(x), summed as char * 128^i.
double prng_hash(const char *seed);
// Math.seed(x) / Prng.seed(x). Seeds are ASCII strings, as they come from the page's "?seed=" parameter.
void prng_seed(const char *seed);
// Math.random() / Prng.next().
double prng_next(void);
// The current state Prng.s.
double prng_state(void);

#endif
