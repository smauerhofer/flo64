/* mp3model.c: the MP3 decoder in whole numbers, exactly as the hardware works it out (mp3.md).
     mp3model in.mp3 out.pcm            decodes a file; the samples are 16 bits, left and right in turn
     mp3model in.mp3 out.pcm blocks 8   and writes the filters' input and output for the first 8 granules into the file blocks, for the simulation
     mp3model in.mp3 out.pcm trace file writes what the filters get, all of it: GO (bit 8: after a clear) and 576 values; then fff, the frames, those left out
     mp3model in.mp3 out.pcm both info  a mono sample for both sides; info: frames, left out, and of the last frame: rate, stereo, MPEG-2, kbit/s
     mp3model random blocks seed n      n blocks of random values with random steps
   The tables come from mp3tables.py. All values have 32 bits, 1.0 is 2^26; what does not fit is held at the largest one. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "build/mp3tab.h"

typedef int32_t i32;
typedef int64_t i64;
static long held;                                       /* how often a value did not fit */
static i32 hold(i64 x) { if (x > INT32_MAX) { held++; return INT32_MAX; } if (x < INT32_MIN) { held++; return INT32_MIN; } return (i32)x; }
static i32 down(i64 x, int n) { return hold((x + ((i64)1 << (n - 1))) >> n); }        /* rounded: the half goes up */

/* ================================================================ the filters */
static i32 values[2][576], overlap[2][32][18], past[2][16][32];
static int  slot[2];                                    /* where the filter bank's newest 32 are */

/* cos(j * pi / 72), cos(j * pi / 64), by the quarter circle */
static i32 cos72(int j) { j %= 144; if (j > 72) j = 144 - j; return j <= 36 ? COS[j] : -COS[72 - j]; }
static i32 cos64(int j) { j &= 127; if (j > 64) j = 128 - j; return j <= 32 ? COS64[j] : -COS64[64 - j]; }

static void alias(i32 *x, int borders)
{
    for (int b = 1; b <= borders; b++)
        for (int i = 0; i < 8; i++) {
            i64 d = x[18 * b - 1 - i], u = x[18 * b + i];
            x[18 * b - 1 - i] = down(d * CS[i] + u * CA[i], 24);
            x[18 * b + i]     = down(u * CS[i] - d * CA[i], 24);
        }
}

/* The window's value i for a long block of type 0 start 1, stop 3: a sine, 1 or 0 */
static i32 window36(int type, int i)
{
    if (type == 3) i = 35 - i;                          /* stop is start backwards */
    if (type == 0 || i < 18) return cos72(144 + 2 * i + 1 - 36);
    if (i < 24) return 1 << 24;
    if (i < 30) return cos72(144 + 6 * (i - 18) + 3 - 36);
    return 0;
}

/* First 18 sums: the other 18 are the same ones mirrored. Then every output is one or two of them times the window */
static void imdct(i32 *x, i32 *over, int type, int odd)
{
    i32 out[36], sums[18], y;
    for (int n = 0; n < 18; n++) {
        int w = n / 6, i = n % 6, angle = type != 2 ? 2 * (n < 9 ? n : n + 9) + 19 : 3 * (2 * (i < 3 ? i : i + 3) + 7);
        i64 sum = 0;
        for (int k = 0; k < (type != 2 ? 18 : 6); k++) sum += (i64)x[type != 2 ? k : 3 * k + w] * cos72(angle * (2 * k + 1));
        sums[n] = down(sum, 24);
    }
    for (int p = 0; p < 36; p++) {
        i64 sum = 0;
        if (type != 2) sum = (i64)(p < 9 ? sums[p] : p < 18 ? -(i64)sums[17 - p] : p < 27 ? sums[p - 9] : sums[44 - p]) * window36(type, p);
        else
            for (int w = 0; w < 3; w++) {
                int a = p - 6 - 6 * w;
                if (a < 0 || a > 11) continue;
                sum += (i64)(a < 3 ? sums[6 * w + a] : a < 6 ? -(i64)sums[6 * w + 5 - a] : a < 9 ? sums[6 * w + a - 3] : sums[6 * w + 14 - a])
                       * cos72(144 + 6 * a + 3 - 36);
            }
        out[p] = down(sum, 24);
    }
    for (int i = 0; i < 18; i++) {
        y = hold((i64)out[i] + over[i]);
        x[i] = (odd && (i & 1)) ? hold(-(i64)y) : y;    /* every second sample of every second band is turned over */
        over[i] = out[i + 18];
    }
}

/* 32 values, one of each band, into 32 samples */
static void bank(int ch, const i32 *x, int step, int16_t *pcm, int apart)
{
    int s = slot[ch] = (slot[ch] - 1) & 15;
    for (int n = 0; n < 32; n++) {                      /* the 64 values of the standard are these 32, mirrored */
        i64 sum = 0;
        for (int k = 0; k < 32; k++) sum += (i64)x[k * step] * cos64(n * (2 * k + 1));
        past[ch][s][n] = down(sum, 24);
    }
    for (int j = 0; j < 32; j++) {
        i64 sum = 0;
        for (int i = 0; i < 16; i++) {
            /* D[j + 32 i] times V[128 (i / 2) + j], with i odd V[128 (i / 2) + 96 + j]; V[v] of a slot is its A[16 + v] */
            int a = 16 + j + ((i & 1) ? 32 : 0), neg = 0, d = j + 32 * i;
            i32 v, w = d <= 256 ? WINDOW[d] : WINDOW[512 - d];
            if (a > 64) { neg = 1; a = a - 64; } else if (a > 32) { neg = 1; a = 64 - a; }
            v = a == 32 ? 0 : past[ch][(s + i) & 15][a];
            if (d & 64) neg ^= 1;
            sum += neg ? -(i64)v * w : (i64)v * w;
        }
        sum = (sum + (1 << 26)) >> 27;
        pcm[j * apart] = (int16_t)(sum > 32767 ? 32767 : sum < -32768 ? -32768 : sum);
    }
}

/* GO's bits: 0 the channel, 2..1 the window, 3 mixed, 4 alias, 5 IMDCT, 6 filter bank */
static void filters(int go, int16_t *pcm, int apart)
{
    int ch = go & 1, type = (go >> 1) & 3, mixed = (go >> 3) & 1;
    i32 *x = values[ch];
    if (go & 16) alias(x, type != 2 ? 31 : mixed ? 1 : 0);
    if (go & 32) for (int b = 0; b < 32; b++) imdct(x + 18 * b, overlap[ch][b], mixed && b < 2 ? 0 : type, b & 1);
    if (go & 64) for (int t = 0; t < 18; t++) bank(ch, x + t, 18, pcm + 32 * t * apart, apart);
}

/* ================================================================ the stream */
static uint8_t *in;
static long size;
static uint8_t main_[4096];                             /* the reservoir and the frame's main data */
static int  main_bytes;
static long pos;                                        /* the next bit */
static const uint8_t *from;
static long stop;                                       /* from here on only zeros come */
static unsigned bits(int n) { unsigned v = 0; while (n--) { v = 2 * v + (pos < stop ? (from[pos >> 3] >> (7 - (pos & 7))) & 1 : 0); pos++; } return v; }

typedef struct { int length, big, gain, compress, type, mixed, table[3], region[2], sub[3], pre, scale, count1, scfsi, kind; } granule;
static uint8_t ist[2][39];                              /* the last granule's scale factors; 255: not a position for intensity */
static int     top[3];                                  /* the last band of the right channel that is not all 0, for each window */

#define FREE 1537                                       /* a frame of free format is shorter */
static int valid(const uint8_t *h) { return h[0] == 0xFF && (h[1] & 0xF6) == 0xF2 && (h[2] >> 4) != 15 && ((h[2] >> 2) & 3) != 3; }
static int like(const uint8_t *a, const uint8_t *b)
{ return valid(b) && !((a[1] ^ b[1]) & 0xFE) && !((a[2] ^ b[2]) & 0x0C) && !(a[2] >> 4) == !(b[2] >> 4); }
static int frame_size(const uint8_t *h, int free_)      /* without the padding */
{
    static const int kbit[2][15] = {{0,8,16,24,32,40,48,56,64,80,96,112,128,144,160}, {0,32,40,48,56,64,80,96,112,128,160,192,224,256,320}};
    static const int hz[2][3] = {{22050, 24000, 16000}, {44100, 48000, 32000}};
    int v1 = (h[1] >> 3) & 1, r = (h[2] >> 2) & 3, k = kbit[v1][h[2] >> 4];
    return k ? (v1 ? 144000 : 72000) * k / hz[v1][r] : free_;
}

/* 2^(e / 12) * p, p with 14 binary places, into a value */
static i32 raise(i64 p, int e)
{
    int k = ((e % 12) + 12) % 12, n = 12 - (e - k) / 12;
    p *= ROOT[k];
    return n > 62 ? 0 : n > 0 ? down(p, n) : n > -12 ? hold(p > ((i64)1 << 45) ? INT64_MAX : p << -n) : p ? hold(INT64_MAX) : 0;
}
static i32 value(int x, int quarter)                    /* x^(4/3) * 2^(quarter / 4) */
{
    int s = 0;
    i64 p;
    if (!x) return 0;
    while (x < 256) { x *= 2; s--; }
    while ((x >> s) >= 512) s++;
    if (s > 0) { int m = x >> s, rest = x & ((1 << s) - 1); p = POWER[m - 256] + (((i64)(POWER[m - 255] - POWER[m - 256]) * rest) >> s); }
    else p = POWER[x - 256];
    return raise(p, 3 * quarter + 16 * s);
}

static void scale_and_huffman(int v1, int rate, int ch, int intensity, int ms, const granule *g)
{
    long end = stop = pos + g->length;
    const uint8_t *part = PARTS[2 - (g->kind == 0 ? 2 : g->kind == 1 ? 1 : 0)];
    int size_[4], scfsi = g->scfsi, sf[40] = {0}, n = 0, shift = g->scale + 1;
    if (v1) {
        static const uint8_t code[16] = {0, 1, 2, 3, 12, 5, 6, 7, 9, 10, 11, 13, 14, 15, 18, 19};
        size_[0] = size_[1] = code[g->compress] >> 2; size_[2] = size_[3] = code[g->compress] & 3;
    } else {
        static const uint8_t mod[6][4] = {{5,5,4,4}, {5,5,4,1}, {4,3,1,1}, {5,6,6,1}, {4,4,4,1}, {4,3,1,1}};
        int right = intensity && ch, k = right ? 3 : 0, c = g->compress >> right, all;
        while (c >= (all = mod[k][0] * mod[k][1] * mod[k][2] * mod[k][3])) { c -= all; k++; }
        for (int i = 3; i >= 0; i--) { size_[i] = c % mod[k][i]; c /= mod[k][i]; }
        part += 4 * (k + 1);
        scfsi = 0;
    }
    for (int i = 0; i < 4; i++)
        for (int k = 0; k < part[i]; k++, n++)
            if (scfsi & (8 >> i)) sf[n] = ist[ch][n];
            else { sf[n] = bits(size_[i]); ist[ch][n] = (!v1 && size_[i] && sf[n] == (1 << size_[i]) - 1) ? 255 : sf[n]; }
    /* the bands behind the last scale factor have 0 */
    const uint8_t *width = BANDS[6 * g->kind + rate];
    int longs = g->kind == 0 ? 22 : g->kind == 2 ? 0 : v1 ? 8 : 6;
    if (g->kind == 0 && g->pre) { static const uint8_t pre[10] = {1,1,1,1,2,2,3,3,3,2}; for (int i = 0; i < 10; i++) sf[11 + i] += pre[i]; }

    i32 *x = values[ch];
    int at = 0, band = 0, left = width[0], region = 0, in_region = g->region[0] + 1, pairs = g->big, quarter = 0;
    memset(x, 0, 576 * 4);
    top[0] = top[1] = top[2] = -1;
#define QUARTER (g->gain - 210 - (ms ? 2 : 0) - (sf[band] << shift) - (band >= longs ? 8 * g->sub[(band - longs) % 3] : 0))
#define PUT(v, sign) if (at < 576) do { x[at] = (sign) ? -value(v, quarter) : value(v, quarter); \
        if (v) top[g->kind == 0 ? 0 : band % 3] = band; \
        at++; if (!--left) { left = width[++band]; if (!--in_region && region < 2) in_region = ++region == 1 ? g->region[1] + 1 : 999; quarter = QUARTER; } } while (0)
    quarter = QUARTER;
    while (pairs-- > 0 && at < 576 && pos < end) {
        int t = g->table[region], v[2] = {0, 0}, s[2] = {0, 0}, node = START[t];
        if (node != 0xFFF) {
            while (!(node & 0x8000)) node = NODES[node][bits(1)];
            v[0] = (node >> 4) & 15; v[1] = node & 15;
            for (int i = 0; i < 2; i++) { if (v[i] == 15) v[i] += bits(LINBITS[t]); if (v[i]) s[i] = bits(1); }
        }
        if (pos > end) break;
        PUT(v[0], s[0]); PUT(v[1], s[1]);
    }
    while (at < 576 && pos < end) {
        int node = START[32 + g->count1], s = 0;
        while (!(node & 0x8000)) node = NODES[node][bits(1)];
        for (int i = 3; i >= 0; i--) if (node >> i & 1) s |= bits(1) << i;
        if (pos > end) break;
        for (int i = 3; i >= 0; i--) PUT(node >> i & 1, s >> i & 1);
    }
    pos = end;
}

static i32 times(i32 a, i32 c) { return down((i64)a * c, 24); }

static void stereo(int v1, int rate, int intensity, int ms, const granule *g)     /* g: the right channel's */
{
    const uint8_t *width = BANDS[6 * g->kind + rate];
    int longs = g->kind == 0 ? 22 : g->kind == 2 ? 0 : v1 ? 8 : 6, bands = g->kind == 0 ? 22 : g->kind == 2 ? 39 : longs + 30, at = 0;
    i32 *l = values[0], *r = values[1];
    if (intensity) {
        int blocks = g->kind == 0 ? 1 : 3;
        if (longs) top[0] = top[1] = top[2] = top[0] > top[1] ? (top[0] > top[2] ? top[0] : top[2]) : (top[1] > top[2] ? top[1] : top[2]);
        for (int i = 0; i < blocks; i++) {              /* the last band has no position of its own: the one before it */
            int last = bands - blocks + i, prev = last - blocks;
            ist[1][last] = top[i] >= prev ? (v1 ? 3 : 0) : ist[1][prev];
        }
    }
    for (int b = 0; b < bands; b++) {
        int p = ist[1][b], is = intensity && b > top[g->kind == 0 ? 0 : b % 3] && p < (v1 ? 7 : 64);
        for (int i = 0; i < width[b]; i++, at++)
            if (is) {
                i32 a = l[at], kl, kr;
                if (v1) { const int *pan = ms ? PAN2 : PAN; kl = pan[p]; kr = pan[6 - p]; }
                else {
                    int e = (ms ? 6 : 0) - ((((p + 1) >> 1) * 3) << (g->compress & 1)), k = ((e % 12) + 12) % 12, n = (k - e) / 12;
                    kl = ms ? PAN2[6] : 1 << 24;
                    kr = n > 24 ? 0 : n >= 0 ? (ROOT[k] >> n) : ROOT[k];
                    if (p & 1) { i32 t = kl; kl = kr; kr = t; }
                }
                l[at] = times(a, kl); r[at] = times(a, kr);
            } else if (ms) { i32 a = l[at], b_ = r[at]; l[at] = hold((i64)a + b_); r[at] = hold((i64)a - b_); }
    }
}

static void reorder(i32 *x, int rate, const granule *g)     /* short blocks: band by band the three windows, into every third value */
{
    if (!g->kind) return;
    const uint8_t *w = BANDS[12 + rate] + (g->kind == 1 ? 9 : 0);
    i32 y[576];
    int at = g->kind == 1 ? 36 : 0;
    memcpy(y, x, sizeof y);
    for (; *w && at < 576; at += 3 * *w, w += 3)
        for (int i = 0; i < *w; i++) for (int k = 0; k < 3; k++) x[at + 3 * i + k] = y[at + k * *w + i];
}

static FILE *blocks, *trace;                            /* trace: what the stream's part gives the filters */
static int   cleared;
static int   nblocks;
static void show(int go, int16_t *pcm, int apart)       /* the filters, with what goes in and comes out for the simulation */
{
    i32 *x = values[go & 1];
    fprintf(blocks, "%x\n", go);
    for (int i = 0; i < 576; i++) fprintf(blocks, "%08x\n", (unsigned)x[i]);
    filters(go, pcm, apart);
    for (int i = 0; i < 576; i++) fprintf(blocks, "%08x\n", (unsigned)x[i]);
    for (int i = 0; i < 576; i++) fprintf(blocks, "%08x\n", go & 64 ? (uint16_t)pcm[i * apart] : 0);
}
static int random_blocks(unsigned seed, int n)          /* any steps, any window, small and far too large values */
{
    static int16_t pcm[576];
    srand(seed);
    while (n--) {
        int go = rand() & 127, loud = rand() % 33, sparse = rand() % 6;
        for (int i = 0; i < 576; i++) { uint32_t v = (uint32_t)rand() << 20 ^ (uint32_t)rand() << 10 ^ (uint32_t)rand(); values[go & 1][i] = loud ? (i32)v >> (loud - 1) : 0; }
        if (sparse < 2)                                 /* sums that end in exactly a half, and values at both ends of the range */
            for (int i = 0; i < 576; i++) values[go & 1][i] = rand() & 7 ? 0 : (sparse ? 1 << 23 : INT32_MAX) ^ -(rand() & 1);
        show(go, pcm, 1);
    }
    return 0;
}

/* One frame, h its header, n its bytes; the samples per channel, 0: left out */
static int frame(const uint8_t *h, int n, int16_t *pcm)
{
    int v1 = (h[1] >> 3) & 1, rate = 3 * v1 + ((h[2] >> 2) & 3), mode = h[3] >> 6, nch = mode == 3 ? 1 : 2;
    int joint = mode == 1, intensity = joint && (h[3] & 16), ms = joint && (h[3] & 32), grs = v1 ? 2 : 1, begin, ok, have, sum = 0;
    granule g[2][2] = {0};
    int si[2] = {0, 0};
    from = h; stop = 1 << 20; pos = 32 + ((h[1] & 1) ? 0 : 16);
    if (v1) { begin = bits(9); bits(nch == 1 ? 5 : 3); for (int c = 0; c < nch; c++) si[c] = bits(4); }
    else    { begin = bits(8); bits(nch); }
    for (int gr = 0; gr < grs; gr++) for (int c = 0; c < nch; c++) {
        granule *q = &g[gr][c];
        q->length = bits(12); sum += q->length; q->big = bits(9); q->gain = bits(8); q->compress = bits(v1 ? 4 : 9);
        if (q->big > 288) return -1;
        q->region[0] = 7; q->region[1] = 254;
        if (bits(1)) {
            q->type = bits(2); q->mixed = bits(1);
            if (!q->type) return -1;
            for (int i = 0; i < 2; i++) q->table[i] = bits(5);
            for (int i = 0; i < 3; i++) q->sub[i] = bits(3);
            if (q->type == 2) { q->kind = q->mixed ? 1 : 2; if (!q->mixed) q->region[0] = 8; }
        } else {
            for (int i = 0; i < 3; i++) q->table[i] = bits(5);
            q->region[0] = bits(4); q->region[1] = bits(3);
        }
        q->pre = v1 ? bits(1) : q->compress >= 500; q->scale = bits(1); q->count1 = bits(1);
        q->scfsi = gr && q->type != 2 ? si[c] : 0;
    }
    pos = (pos + 7) & ~7;
    have = pos >> 3;
    if (have > n || sum > 8 * (n - have + begin)) return -1;
    /* the main data begins `begin` bytes before this frame's */
    ok = main_bytes >= begin;
    if (ok) memmove(main_, main_ + main_bytes - begin, begin); else begin = main_bytes;
    memcpy(main_ + begin, h + have, n - have);
    main_bytes = begin + n - have;
    if (ok) {
        from = main_; pos = 0;
        for (int gr = 0; gr < grs; gr++) {
            for (int c = 0; c < nch; c++) scale_and_huffman(v1, rate, c, intensity, ms, &g[gr][c]);
            if (nch == 2) stereo(v1, rate, intensity, ms, &g[gr][1]);
            for (int c = 0; c < nch; c++) {
                granule *q = &g[gr][c];
                int go = c | q->type << 1 | q->mixed << 3 | 0x70;
                reorder(values[c], rate, q);
                if (trace) { fprintf(trace, "%x\n", go | cleared << 8); cleared = 0; for (int i = 0; i < 576; i++) fprintf(trace, "%08x\n", (unsigned)values[c][i]); }
                if (blocks && nblocks > 0) { nblocks--; show(go, pcm + 576 * nch * gr + c, nch); }
                else filters(go, pcm + 576 * nch * gr + c, nch);
            }
        }
    }
    if (main_bytes > 511) { memmove(main_, main_ + main_bytes - 511, 511); main_bytes = 511; }
    return ok ? 576 * grs : 0;
}

static void clear(void) { cleared = 1; memset(overlap, 0, sizeof overlap); memset(past, 0, sizeof past); main_bytes = 0; }

int main(int argc, char **argv)
{
    if (argc == 5 && !strcmp(argv[1], "random")) { blocks = fopen(argv[2], "w"); return random_blocks(atoi(argv[3]), atoi(argv[4])); }
    if (argc < 3) { puts("mp3model in.mp3 out.pcm [blocks [n]]   or   mp3model random blocks seed n"); return 1; }
    FILE *f = fopen(argv[1], "rb"), *o = fopen(argv[2], "wb");
    if (!f || !o) { puts("mp3model: no such file"); return 1; }
    static int16_t pcm[2304];
    uint8_t last[4] = {0};
    int free_ = 0, sync = 0, frames = 0, bad = 0;
    fseek(f, 0, SEEK_END); size = ftell(f); rewind(f);
    in = calloc(size + 4096, 1);
    if (fread(in, 1, size, f) != (size_t)size) return 1;
    int both = argc == 5 && !strcmp(argv[3], "both");
    if (both) ;
    else if (argc == 5 && !strcmp(argv[3], "trace")) trace = fopen(argv[4], "w");
    else if (argc > 3) { blocks = fopen(argv[3], "w"); nblocks = argc > 4 ? atoi(argv[4]) : 8; }
    for (long at = 0; at + 4 <= size;) {
        const uint8_t *h = in + at;
        int n;
        if (!valid(h) || (sync && !like(last, h))) { sync = 0; at++; continue; }
        if (!sync && !(h[2] >> 4)) {                    /* free format: the next header like this one says how long a frame is */
            int k;
            for (k = 24; k < FREE && at + k + 4 <= size && !like(h, h + k); k++) ;
            if (k == FREE || at + k + 4 > size) { at++; continue; }
            free_ = k - ((h[2] >> 1) & 1);
        }
        n = frame_size(h, free_) + ((h[2] >> 1) & 1);
        if (at + n > size || (!sync && at + n + 4 <= size && !like(h, h + n))) { sync = 0; at++; continue; }
        if (!sync) clear();
        sync = 1; memcpy(last, h, 4);
        int k = frame(h, n, pcm);
        if (k > 0 && both && (h[3] >> 6) == 3) for (int i = 0; i < k; i++) { fwrite(pcm + i, 2, 1, o); fwrite(pcm + i, 2, 1, o); }
        else if (k > 0) fwrite(pcm, 2, k * ((h[3] >> 6) == 3 ? 1 : 2), o);
        if (k > 0) frames++; else bad++;
        if (k < 0) { sync = 0; at++; } else at += n;
    }
    if (both) {
        static const int hz[2][3] = {{22050, 24000, 16000}, {44100, 48000, 32000}};
        int v1 = (last[1] >> 3) & 1, r = (last[2] >> 2) & 3, n = frame_size(last, 0);
        FILE *info = fopen(argv[4], "w");
        fprintf(info, "%d %d %d %d %d %d\n", frames, bad, hz[v1][r], (last[3] >> 6) != 3, !v1, (n * (hz[v1][r] / 50) + 720 * (1 + v1)) / (1440 * (1 + v1)));
        fclose(info);
    }
    if (trace) fprintf(trace, "fff\n%x\n%x\n", frames, bad);
    printf("%d frames, %d left out, %ld values held\n", frames, bad, held);
    return 0;
}
