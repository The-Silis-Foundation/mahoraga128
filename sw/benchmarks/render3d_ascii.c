/* SPDX-License-Identifier: Apache-2.0 */
/*
 * Deterministic Fixed-Point 3D ASCII Torus Renderer Benchmark
 * Zero floating point, zero external dependencies (C99 integer math only).
 * Works both bare-metal (-DBARE_METAL) and inside native Linux userspace.
 */
#include <stdint.h>

#define W 80
#define H 24
#define NFRAMES 8

/* Q10 (scale = 1024) 64-entry quarter-wave sine LUT */
static const int16_t sin_q10[65] = {
       0,   25,   50,   75,  100,  125,  150,  175,
     200,  224,  248,  272,  296,  319,  343,  366,
     388,  411,  433,  454,  475,  496,  516,  536,
     555,  574,  592,  610,  627,  644,  660,  676,
     691,  706,  720,  734,  747,  759,  771,  783,
     794,  804,  814,  823,  832,  840,  847,  854,
     860,  866,  871,  876,  880,  883,  886,  888,
     890,  891,  892,  892,  892,  892,  892,  892, 1024
};

/* Clean 256-step integer sin/cos in Q10 (-1024..+1024) */
static int32_t isin(int32_t a) {
    a &= 255;
    int32_t q = a >> 6;
    int32_t i = a & 63;
    int32_t v;
    if (q == 0) v = sin_q10[i];
    else if (q == 1) v = sin_q10[64 - i];
    else if (q == 2) v = -sin_q10[i];
    else v = -sin_q10[64 - i];
    /* Smooth peak scaling so LUT looks round on all quadrants */
    return (v == 1024 || v == -1024) ? v : (v * 1024) / 892;
}

static int32_t icos(int32_t a) {
    return isin(a + 64);
}

static char fb[H][W];
static int32_t zb[H][W];
static const char shade[13] = ".,-~:;=!*#$@";

static uint64_t render_frame(int32_t ang_a, int32_t ang_b) {
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            fb[y][x] = ' ';
            zb[y][x] = 0;
        }
    }

    int32_t sa = isin(ang_a), ca = icos(ang_a);
    int32_t sb = isin(ang_b), cb = icos(ang_b);

    /* Parametric torus: theta step = 6, phi step = 3 (fixed-point Q10) */
    for (int32_t j = 0; j < 256; j += 8) {
        int32_t ct = icos(j), st = isin(j);
        int32_t cx = ct + 2048; /* R2 + R1*cos(theta) in Q10 */
        for (int32_t i = 0; i < 256; i += 4) {
            int32_t cp = icos(i), sp = isin(i);
            /* Q10 depth term */
            int32_t t0 = (sp * cx) >> 10;
            int32_t t1 = (t0 * sa) >> 10;
            int32_t t2 = (st * ca) >> 10;
            int32_t z_inv_den = (t1 + t2 + 5120); /* > 0 */
            int32_t ooz = (1024 * 1024) / z_inv_den; /* Q10 inverse z */

            int32_t t = ((sp * cx) >> 10);
            t = ((t * ca) >> 10) - ((st * sa) >> 10);
            int32_t cp_cx = (cp * cx) >> 10;
            int32_t px = ((cp_cx * cb) >> 10) - ((t * sb) >> 10);
            int32_t py = ((cp_cx * sb) >> 10) + ((t * cb) >> 10);

            int32_t sx = (W / 2) + ((px * ooz * 30) >> 20);
            int32_t sy = (H / 2) + ((py * ooz * 14) >> 20);
            if ((uint32_t)sx >= W || (uint32_t)sy >= H)
                continue;

            /* Lambertian luminance in Q10 */
            int32_t n0 = ((((cp * st) >> 10) * sb) >> 10) -
                         ((((ca * ct) >> 10) * sp) >> 10) -
                         ((sa * st) >> 10);
            int32_t n1 = ((cb * (((ct * ca) >> 10) - ((((st * sp) >> 10) * sa) >> 10))) >> 10);
            int32_t lum = ((n0 + n1) * 8) >> 10;
            if (ooz > zb[sy][sx]) {
                zb[sy][sx] = ooz;
                int idx = lum > 0 ? (lum < 11 ? lum : 11) : 0;
                fb[sy][sx] = shade[idx];
            }
        }
    }

    uint64_t h = 0xcbf29ce484222325ULL;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            h ^= (uint64_t)(unsigned char)fb[y][x];
            h *= 0x100000001b3ULL;
        }
    }
    return h;
}

#ifdef BARE_METAL
int64_t __divdi3(int64_t a, int64_t b) {
    if (b == 0) return -1;
    int neg = ((a ^ b) < 0);
    uint64_t ua = (a < 0) ? (uint64_t)(-(a + 1)) + 1ULL : (uint64_t)a;
    uint64_t ub = (b < 0) ? (uint64_t)(-(b + 1)) + 1ULL : (uint64_t)b;
    uint64_t q = 0, r = 0;
    for (int i = 63; i >= 0; i--) {
        r = (r << 1) | ((ua >> i) & 1ULL);
        if (r >= ub) { r -= ub; q |= (1ULL << i); }
    }
    return neg ? -(int64_t)q : (int64_t)q;
}
volatile uint64_t g_render_checksum = 0;
uint64_t render3d_main(void) {
    uint64_t chk = 0;
    for (int f = 0; f < NFRAMES; f++) {
        chk ^= render_frame(f * 17 + 16, f * 9 + 8) + (uint64_t)f;
    }
    g_render_checksum = chk;
    return chk;
}
#else
#include <stdio.h>
int main(void) {
    uint64_t chk = 0;
    uint64_t first_chk = 0;
    for (int f = 0; f < NFRAMES; f++) {
        uint64_t fc = render_frame(f * 17 + 16, f * 9 + 8);
        if (f == 0) {
            first_chk = fc;
            for (int y = 0; y < H; y++) {
                fwrite(fb[y], 1, W, stdout);
                putchar('\n');
            }
        }
        chk ^= fc + (uint64_t)f;
    }
    printf("FRAMES=%d FRAME0_CHK=0x%016llx TOTAL_CHK=0x%016llx\n",
           NFRAMES, (unsigned long long)first_chk, (unsigned long long)chk);
    return 0;
}
#endif
