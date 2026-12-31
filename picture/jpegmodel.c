// jpegmodel.c: the JPEG decoder in whole numbers (jpeg.md). The hardware must give the same pixels, bit for bit.
//   jpegmodel in.jpg out.raw [shrink=0..3] [fmt=1|2]    a line for each picture; its pixels, one picture after the other
//       [fill] [skip=N] [info=FILE]                     for jpeg_tb.v: what is not drawn has bytes A5; every Nth picture is left out; the headers and errors
//   jpegmodel in.jpg out.raw fancy                      only to compare with libjpeg: the colours made smooth as it does
//   jpegmodel mcus out.txt SEED COUNT                   random blocks, their samples and pixels, for pixels_tb.v
//   jpegmodel trace in.jpg out.txt SKIP                 what the stream's part gives, for jpegstream_tb.v; every SKIPth picture is left out (0: none)
//   jpegmodel ieee                                      the transform against IEEE 1180's limits (jpeg.md, "The numbers")
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

typedef unsigned char u8;
typedef struct { int have, code[17], count[17], first[17]; u8 symbol[256]; } Huff;    // of each length: the first code, how many, the first symbol's place

enum { OK, KIND, BROKEN, DATA };                // ERROR's codes: a kind not decoded; a bad header; damaged data

static const u8 zigzag[64] = {
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63 };

// ================================================================ the file and its bits
static u8  *file;
static long size, at;
static int  eof;                                // somebody wanted a byte behind the end
static int  byte_(void) { if (at < size) return file[at++]; eof = 1; return -1; }

static unsigned long long bits; static int have_bits, marker, over;    // marker: the one that has stopped the bits, -1 the file's end, 0 none
static void bits_begin(void) { bits = 0; have_bits = 0; marker = 0; over = 0; }
static int bit(void) {                          // behind a marker only zeros; then `over`
    if (!have_bits) {
        int b = 0;
        if (!marker) {
            b = byte_();
            if (b < 0) { marker = -1; b = 0; }
            else if (b == 0xFF) {
                int m = byte_(); while (m == 0xFF) m = byte_();
                if (m) { marker = m; b = 0; }
            }
        }
        if (marker) over = 1;
        bits = b; have_bits = 8;
    }
    return bits >> --have_bits & 1;
}
static int more(int n) { int v = 0; while (n--) v = v << 1 | bit(); return v; }
static int value(int n) { int v = more(n); return n && v < 1 << (n - 1) ? v - (1 << n) + 1 : v; }

// ================================================================ the tables and the picture's header
static Huff huff[2][2];                         // [0 DC, 1 AC][which]; they stay from picture to picture
static int  quant[4][64], quant_have;           // in zigzag order
static int  width, height, parts, hs, vs, rgb, restart_, adobe;    // hs, vs: 1 if the luma has twice the columns, the rows
static struct { int id, q, dc, ac, pred; } part[3];

static int word(void) { int a = byte_(), b = byte_(); return a < 0 || b < 0 ? -1 : a << 8 | b; }

static int tables(int m, int n) {               // DQT, DHT: n bytes
    while (n > 0) {
        int t = byte_(), i, j;
        n--;
        if (m == 0xDB) {
            if ((t & 15) > 3 || t >> 4 > 1 || n < 64 << (t >> 4)) return BROKEN;
            for (i = 0; i < 64; i++) quant[t & 3][i] = t >> 4 ? word() : byte_();
            if (eof) return BROKEN;
            n -= 64 << (t >> 4); quant_have |= 1 << (t & 3);
        } else {
            Huff *h; int sum = 0, code = 0;
            if (t & 0xEE) return BROKEN;
            h = &huff[t >> 4][t & 1]; h->have = 0;
            if (n < 16) return BROKEN;
            for (i = 1; i <= 16; i++) {
                h->count[i] = byte_(); if (eof) return BROKEN;
                h->first[i] = sum; h->code[i] = code;
                sum += h->count[i]; code += h->count[i];
                if (code > 1 << i) return BROKEN;
                code <<= 1;
            }
            n -= 16;
            if (sum > (t >> 4 ? 256 : 16) || n < sum) return BROKEN;
            for (j = 0; j < sum; j++) h->symbol[j] = byte_();
            if (eof) return BROKEN;
            n -= sum; h->have = 1;
        }
    }
    return OK;
}

static int frame(int m, int n) {                // SOF
    int i, p, s;
    if (m != 0xC0 && m != 0xC1) return KIND;
    if (n < 6) return BROKEN;
    p = byte_(); height = word(); width = word(); parts = byte_();
    if (eof) return BROKEN;
    if (p != 8 || !height || (parts != 1 && parts != 3)) return KIND;
    if (!width || n != 6 + 3 * parts) return BROKEN;
    hs = vs = 0;
    for (i = 0; i < parts; i++) {
        part[i].id = byte_(); s = byte_(); part[i].q = byte_();
        if (eof || part[i].q > 3) return BROKEN;
        if (parts == 1) continue;               // alone: a block is a block
        if (i == 0) { if ((s & 0xCC) || !(s & 15) || !(s >> 4) || (s & 15) == 3 || s >> 4 == 3) return KIND; hs = s >> 5; vs = s >> 1 & 1; }
        else if (s != 0x11) return KIND;
    }
    return OK;
}

static int scan(int n) {                        // SOS
    int i;
    if (!parts || n < 1) return BROKEN;
    i = byte_(); if (eof) return BROKEN;
    if (i != parts) return KIND;          // a picture in several scans
    if (n != 4 + 2 * parts) return BROKEN;
    for (i = 0; i < parts; i++) {
        int id = byte_(), t = byte_();
        if (eof) return BROKEN;
        if (id != part[i].id) return KIND;
        if (t & 0xEE) return BROKEN;
        part[i].dc = t >> 4; part[i].ac = t & 1;
        if (!huff[0][t >> 4].have || !huff[1][t & 1].have || !(quant_have >> part[i].q & 1)) return BROKEN;
    }
    at += 3; if (at > size) { at = size; return BROKEN; }
    rgb = parts == 3 && (adobe == 0 || (adobe < 0 && part[0].id == 'R' && part[1].id == 'G' && part[2].id == 'B'));
    return OK;
}

// from the last picture's end to the next one's data. -1: no picture any more
static int header(void) {
    int m, n, e, i; long next;
    for (;;) {                                  // SOI, wherever it is
        m = byte_();
        while (m == 0xFF) { m = byte_(); if (m == 0xD8) goto found; }
        if (m < 0) return -1;
    }
found:
    parts = 0; restart_ = 0; adobe = -1; width = height = hs = vs = rgb = 0;
    for (;;) {
        m = byte_(); if (m != 0xFF) return BROKEN;
        while (m == 0xFF) m = byte_();
        if (m < 0 || m == 0 || m == 0xD9) return BROKEN;
        if (m == 1 || (m >= 0xD0 && m <= 0xD8)) continue;       // without a length
        n = word() - 2; if (n < 0) return BROKEN;
        next = at + n;
        e = OK;
        if (m == 0xDB || m == 0xC4) e = tables(m, n);
        else if (m >= 0xC0 && m <= 0xCF && m != 0xC8 && m != 0xCC) e = frame(m, n);
        else if (m == 0xDD) { if (n != 2) return BROKEN; restart_ = word(); }
        else if (m == 0xEE && n >= 12) {
            static const u8 name[5] = "Adobe"; int same = 1;
            for (i = 0; i < 12; i++) { int b = byte_(); if (i < 5) same &= b == name[i]; if (i == 11 && same) adobe = b; }
        } else if (m == 0xDA) return scan(n);
        if (e) return e;
        if (next > size) { at = size; return BROKEN; }          // the file ends in a segment
        at = next;
    }
}

// ================================================================ a block: its values, then its samples
static int symbol(Huff *h) {                    // -1: no such code
    int code = 0, i;
    for (i = 1; i <= 16; i++) {
        code = code << 1 | bit();
        if (code - h->code[i] < h->count[i] && code >= h->code[i]) return h->symbol[h->first[i] + code - h->code[i]];
    }
    return -1;
}

static int hold(int x, int low, int high) { return x < low ? low : x > high ? high : x; }

static int block(int c, int *v) {               // 0: the data is damaged
    int k, s, *q = quant[part[c].q];
    memset(v, 0, 64 * sizeof *v);
    s = symbol(&huff[0][part[c].dc]);
    if (s < 0 || s > 11) return 0;
    part[c].pred = (short)(part[c].pred + value(s));
    v[0] = hold(part[c].pred * q[0], -2048, 2047);
    for (k = 1; k < 64; k++) {
        s = symbol(&huff[1][part[c].ac]);
        if (s == 0) break;
        if (s < 0 || (s & 15) > 10 || (!(s & 15) && s != 0xF0)) return 0;
        k += s >> 4;
        if (k > 63) return 0;
        if (s & 15) v[zigzag[k]] = hold(value(s & 15) * q[k], -2048, 2047);
    }
    return !over;
}

// cos(k pi / 16) / 2, for k = 0 / sqrt 2; 17 binary places
static const int C[8] = { 46341, 64277, 60547, 54491, 46341, 36410, 25080, 12785 };
static int factor(int u, int x) {               // of value u for sample x
    int k = (2 * x + 1) * u % 32;
    if (!u) return C[0];
    if (k > 16) k = 32 - k;
    return k > 8 ? -C[16 - k] : k == 8 ? 0 : C[k];
}
static int halves;                              // sums of the rows that lie exactly at a half: one in 2 million
static void transform(const int *v, int *out) { // -256 .. 255
    int t[64], x, y, u;
    for (u = 0; u < 8; u++) for (y = 0; y < 8; y++) {           // the columns: 4 binary places stay
        int a = 0;
        for (x = 0; x < 8; x++) a += v[8 * x + u] * factor(x, y);
        t[8 * y + u] = (a + (1 << 12)) >> 13;
    }
    for (y = 0; y < 8; y++) for (x = 0; x < 8; x++) {           // the rows
        long long a = 0;
        for (u = 0; u < 8; u++) a += (long long)t[8 * y + u] * factor(u, x);
        halves += (a & 0x1FFFFF) == 1 << 20;
        out[8 * y + x] = hold((int)((a + (1 << 20)) >> 21), -256, 255);
    }
}

// ================================================================ a picture
static u8  *plane[3];                           // only for fancy
static int  pw[3];
static u8  *out;
static int  bad, drawn, error;
static int  fill;
static FILE *trace;                             // then no pixels are made

static void colour(int y, int cb, int cr, u8 *p) {              // blue, green, red
    int r = y, g = y, b = y;
    if (parts == 3 && rgb) { g = cb; b = cr; }
    else if (parts == 3) {
        cb -= 128; cr -= 128;
        r = y + ((91881 * cr + 32768) >> 16);
        g = y + ((-22554 * cb - 46802 * cr + 32768) >> 16);
        b = y + ((116130 * cb + 32768) >> 16);
    }
    p[0] = hold(b, 0, 255); p[1] = hold(g, 0, 255); p[2] = hold(r, 0, 255);
}

// the samples of block bx, by of part c, made smaller, to their places in the MCU
static void reduce(int c, int bx, int by, int shrink, const int *s, u8 small[3][16][16]) {
    int rx = shrink - (c ? hs : 0), ry = shrink - (c ? vs : 0), x, y, i, j;     // samples that go into one: 2 ^ rx, 2 ^ ry
    if (rx < 0) rx = 0;
    if (ry < 0) ry = 0;
    for (y = 0; y < 8 >> ry; y++) for (x = 0; x < 8 >> rx; x++) {
        int a = 1 << (rx + ry) >> 1;
        for (j = 0; j < 1 << ry; j++) for (i = 0; i < 1 << rx; i++) a += s[8 * ((y << ry) + j) + (x << rx) + i];
        small[c][(by * 8 >> ry) + y][(bx * 8 >> rx) + x] = a >> (rx + ry);
    }
}
// pixel x, y of an MCU
static void pixel(int x, int y, int shrink, u8 small[3][16][16], u8 *p) {
    int ch = hs > shrink ? hs - shrink : 0, cv = vs > shrink ? vs - shrink : 0;
    if (parts == 1) colour(small[0][y][x], 0, 0, p);
    else colour(small[0][y][x], small[1][y >> cv][x >> ch], small[2][y >> cv][x >> ch], p);
}

static void picture(int shrink, int fmt, int fancy) {
    int mw = 8 << hs, mh = 8 << vs, across = (width + mw - 1) / mw, down = (height + mh - 1) / mh;
    int ow = (width + (1 << shrink) - 1) >> shrink, oh = (height + (1 << shrink) - 1) >> shrink, bytes = fmt == 1 ? 2 : 4;
    int mx = 0, my = 0, left = restart_, expect = 0, i, c, x, y, bx, by;
    out = trace ? NULL : calloc((size_t)ow * oh + 1, bytes); bad = drawn = error = 0;
    if (fill && out) memset(out, 0xA5, (size_t)ow * oh * bytes);
    if (fancy) for (c = 0; c < parts; c++) { pw[c] = across * (c ? 8 : mw); plane[c] = calloc((size_t)pw[c] * down, c ? 8 : mh); }
    bits_begin(); for (c = 0; c < 3; c++) part[c].pred = 0;
    while (my < down) {
        u8 small[3][16][16]; int good = 1, skip = 0;
        for (c = 0; c < parts && good; c++) {
            int h = c ? 0 : hs, v = c ? 0 : vs;                 // how many blocks
            for (by = 0; by <= v && good; by++) for (bx = 0; bx <= h && good; bx++) {
                int val[64], s[64];
                i = block(c, val);
                if (trace) {
                    fprintf(trace, "3 %x %x %x\n", !i << 5 | (!i || (c == parts - 1 && bx == h && by == v)) << 4 | by << 3 | bx << 2 | c, mx, my);
                    for (x = 0; i && x < 64; x++) fprintf(trace, x < 63 ? "%x " : "%x\n", val[x] & 0xFFF);
                }
                if (!i) { good = 0; break; }
                if (trace) continue;
                transform(val, s);
                for (i = 0; i < 64; i++) s[i] = hold(s[i] + 128, 0, 255);
                if (fancy) for (i = 0; i < 64; i++) plane[c][((size_t)my * 8 * (v + 1) + 8 * by + i / 8) * pw[c] + mx * 8 * (h + 1) + 8 * bx + i % 8] = s[i];
                reduce(c, bx, by, shrink, s, small);
            }
        }
        if (good) {                                             // its pixels
            drawn++;
            if (!trace)
            for (y = 0; y < mh >> shrink; y++) for (x = 0; x < mw >> shrink; x++) {
                int X = mx * (mw >> shrink) + x, Y = my * (mh >> shrink) + y; u8 p[4], *o;
                if (X >= ow || Y >= oh) continue;
                pixel(x, y, shrink, small, p); p[3] = 255;
                o = out + ((size_t)Y * ow + X) * bytes;
                if (fmt == 2) memcpy(o, p, 4);
                else { o[0] = p[0] >> 3 | (p[1] >> 2 & 7) << 5; o[1] = p[1] >> 5 | (p[2] & 0xF8); }
            }
        } else { bad++; error = DATA; skip = 1; }
        // the next place. A damaged interval: its other MCUs stay as they are, on it goes behind the next restart marker
        for (;;) {
            if (++mx == across) { mx = 0; my++; }
            if (restart_) left--;
            if (my >= down || !skip) break;
            if (restart_ && left == 0) break;
            bad++;
        }
        if (my < down && restart_ && left == 0) {
            int n, d;
            if (!skip && !marker) {             // the bits that fill the last byte do not matter; the marker must follow
                int m = byte_();
                if (m == 0xFF) { while (m == 0xFF) m = byte_(); marker = m > 0 ? m : m < 0 ? -1 : 0; }
                else if (m < 0) marker = -1;
            }
#define ENDS(m) (m < 0 || (m >= 0xD0 && m <= 0xD9))      // a restart, SOI, EOI, the file's end; others come from damage
            if (!ENDS(marker)) error = DATA;
            while (!ENDS(marker)) {             // look for it
                int m = byte_();
                if (m < 0) marker = -1;
                while (m == 0xFF) { m = byte_(); if (m > 0 && m != 0xFF) marker = m; else if (m < 0) marker = -1; }
            }
            if (marker < 0xD0 || marker > 0xD7) { error = DATA; bad += (down - my) * across - mx; break; }
            n = marker - 0xD0; d = (n - expect) & 7;
            if (d) error = DATA;
            if (d > 3) d = 0;                   // up to 3 lost markers: their intervals are left out
            for (d *= restart_; d && my < down; d--) { bad++; if (++mx == across) { mx = 0; my++; } }
            expect = (n + 1) & 7; left = restart_;
            bits_begin(); for (c = 0; c < 3; c++) part[c].pred = 0;
        }
    }
    if (marker == 0xD8) at -= 2;                                // the next picture's
}

// ================================================================ libjpeg's smooth colours (its "fancy upsampling")
static void smooth(void) {
    int c, x, y, cw = (width + hs) >> hs, ch = (height + vs) >> vs; u8 *full[3];
    for (c = 0; c < parts; c++) {
        full[c] = malloc((size_t)width * height);
        for (y = 0; y < height; y++) for (x = 0; x < width; x++) {
            int v;
            if (!c) v = plane[0][(size_t)y * pw[0] + x];
            else {
                int i = x >> hs, j = y >> vs, j2 = !vs ? j : y & 1 ? j + 1 : j - 1, i2 = x & 1 ? i + 1 : i - 1;
                if (j2 < 0) j2 = 0;
                if (j2 >= ch) j2 = ch - 1;
#define P(i, j) plane[c][(size_t)(j) * pw[c] + (i)]
#define SUM(i) (3 * P(i, j) + P(i, j2))
                if (hs && cw <= 2) v = P(i, j);                 // too narrow for it
                else if (hs && vs) v = i2 < 0 ? (SUM(0) * 4 + 8) >> 4 : i2 >= cw ? (SUM(i) * 4 + 7) >> 4 : (3 * SUM(i) + SUM(i2) + (x & 1 ? 7 : 8)) >> 4;
                else if (hs) v = i2 < 0 || i2 >= cw ? P(i, j) : (3 * P(i, j) + P(i2, j) + (x & 1 ? 2 : 1)) >> 2;
                else if (vs) v = (SUM(i) + (y & 1 ? 2 : 1)) >> 2;
                else v = P(i, j);
            }
            full[c][(size_t)y * width + x] = v;
        }
    }
    for (y = 0; y < height; y++) for (x = 0; x < width; x++) {
        size_t i = (size_t)y * width + x;
        colour(full[0][i], parts > 1 ? full[1][i] : 0, parts > 1 ? full[2][i] : 0, out + 4 * i);
    }
}

// ================================================================ IEEE 1180
static long seed = 1;
static int rnd(int low, int high) {
    seed = (int)(seed * 1103515245u + 12345); long i = seed & 0x7FFFFFFE;
    double x = (double)i / 0x7FFFFFFF; return (int)(x * (low + high + 1)) - low;
}
static int ieee(void) {
    static const int range[3][2] = { { 256, 255 }, { 5, 5 }, { 300, 300 } };
    double cs[8][8]; int r, s, n, i, j, k, wrong = 0;
    for (i = 0; i < 8; i++) for (j = 0; j < 8; j++) cs[i][j] = (i ? 0.5 : sqrt(0.125)) * cos((2 * j + 1) * i * acos(-1) / 16);
    for (r = 0; r < 3; r++) for (s = 1; s >= -1; s -= 2) {
        double sum[64] = { 0 }, sq[64] = { 0 }, ome = 0, omse = 0, pme = 0, pmse = 0; int peak = 0;
        seed = 1;
        for (n = 0; n < 10000; n++) {
            int b[64], v[64], got[64]; double t[64], f[64];
            for (i = 0; i < 64; i++) b[i] = s * rnd(range[r][0], range[r][1]);
            for (i = 0; i < 8; i++) for (j = 0; j < 8; j++) { t[8*i+j] = 0; for (k = 0; k < 8; k++) t[8*i+j] += cs[j][k] * b[8*i+k]; }
            for (j = 0; j < 8; j++) for (i = 0; i < 8; i++) { double a = 0; for (k = 0; k < 8; k++) a += cs[i][k] * t[8*k+j]; v[8*i+j] = hold((int)floor(a + 0.5), -2048, 2047); }
            transform(v, got);
            for (i = 0; i < 8; i++) for (j = 0; j < 8; j++) { t[8*i+j] = 0; for (k = 0; k < 8; k++) t[8*i+j] += cs[k][j] * v[8*i+k]; }
            for (j = 0; j < 8; j++) for (i = 0; i < 8; i++) { double a = 0; for (k = 0; k < 8; k++) a += cs[k][i] * t[8*k+j]; f[8*i+j] = floor(a + 0.5); }
            for (i = 0; i < 64; i++) { int e = got[i] - hold((int)f[i], -256, 255); if (abs(e) > peak) peak = abs(e); sum[i] += e; sq[i] += e * e; }
        }
        for (i = 0; i < 64; i++) {
            double m = fabs(sum[i]) / 10000, q = sq[i] / 10000;
            ome += sum[i] / 640000; omse += sq[i] / 640000; if (m > pme) pme = m; if (q > pmse) pmse = q;
        }
        k = peak <= 1 && pmse <= 0.06 && omse <= 0.02 && pme <= 0.015 && fabs(ome) <= 0.0015; wrong += !k;
        printf("%4d .. %3d, sign %2d: peak %d (1), pmse %.4f (0.06), omse %.4f (0.02), pme %.4f (0.015), ome %.5f (0.0015)%s\n", -range[r][0], range[r][1], s, peak, pmse, omse, pme, fabs(ome), k ? "" : "   WRONG");
    }
    { int v[64] = { 0 }, got[64]; transform(v, got); for (i = 0; i < 64; i++) wrong += got[i] != 0; }
    printf("IEEE 1180: %d wrong\n", wrong);
    return wrong != 0;
}

// ================================================================ random MCUs for the simulation (pixels_tb.v), all in hexadecimal
// an MCU: hs vs three-colours rgb shrink bad place blocks; of each block 64 values and 64 samples; the number of pixels, and these
static int dice(int n) { static unsigned long long r = 0; if (n < 0) { r = -n * 0x9E3779B97F4A7C15ull; return 0; } r ^= r << 13; r ^= r >> 7; r ^= r << 17; return (r >> 20) % n; }
static void some_values(int *v) {
    int i, kind = dice(10), n = dice(3) ? dice(12) : 64, big = 2 << dice(10);
    memset(v, 0, 64 * sizeof *v);
    if (kind == 0) return;
    if (kind == 1) { for (i = 0; i < 64; i++) v[i] = dice(2) ? 2047 : -2048; return; }
    if (kind == 2) { int x = dice(8), y = dice(8), f = dice(2); for (i = 0; i < 64; i++) v[i] = ((factor(i / 8, y) < 0) ^ (factor(i % 8, x) < 0) ^ f) ? 2047 : -2048; return; }   // the largest sums
    v[0] = dice(2400) - 1200;
    if (kind == 3) return;
    while (n--) v[dice(dice(2) ? 64 : 10)] = dice(2 * big + 1) - big;
    for (i = 0; i < 64; i++) v[i] = hold(v[i], -2048, 2047);
}
static int mcus(FILE *f, int seed_, int count) {
    int n, i, c, b, shrink = 0, x, y;
    dice(-seed_);
    for (n = 0; n < count; n++) {
        u8 small[3][16][16], p[4]; int blocks, cut, v[64], s[64];
        if (n % 6 == 0) { parts = dice(4) ? 3 : 1; hs = parts == 3 && dice(2); vs = parts == 3 && dice(2); rgb = parts == 3 && !dice(4); shrink = dice(4); }
        blocks = parts == 1 ? 1 : (1 << hs << vs) + 2; cut = dice(5) ? 0 : 1 + dice(blocks);
        fprintf(f, "%x %x %x %x %x %x %x %x\n", hs, vs, parts == 3, rgb, shrink, cut != 0, dice(1 << 30), cut ? cut : blocks);
        for (b = 0; b < (cut ? cut : blocks); b++) {
            int luma = parts == 1 ? 1 : 1 << hs << vs;
            c = b < luma ? 0 : b - luma + 1;
            halves = 0;
            do { some_values(v); transform(v, s); } while (n % 100 == 50 && b == 0 && !halves);
            for (i = 0; i < 64; i++) fprintf(f, "%x ", v[i] & 0xFFF);
            for (i = 0; i < 64; i++) fprintf(f, "%x ", s[i] & 0x1FF);
            fprintf(f, "\n");
            for (i = 0; i < 64; i++) s[i] = hold(s[i] + 128, 0, 255);
            reduce(c, c ? 0 : b & hs, c ? 0 : b >> hs, shrink, s, small);
        }
        x = 8 << hs >> shrink; y = 8 << vs >> shrink;
        fprintf(f, "%x\n", cut ? 0 : x * y);
        for (i = 0; !cut && i < x * y; i++) { pixel(i % x, i / x, shrink, small, p); fprintf(f, "%02x%02x%02x ", p[2], p[1], p[0]); }
        fprintf(f, "\n");
    }
    return fclose(f) != 0;
}

// 1 width height kind: a header; 2 error: a bad one; 3 tag column row, and 64 values if it is good: a block; 4 error, left out: a picture's end; 5: no picture any more
static int traces(int every) {
    int e, n = 0;
    while ((e = header()) >= 0) {
        if (e) { fprintf(trace, "2 %x\n", e); continue; }
        fprintf(trace, "1 %x %x %x\n", width, height, restart_ << 16 | rgb << 3 | (parts == 3) << 2 | vs << 1 | hs);
        if (every && ++n % every == 0) continue;
        picture(0, 2, 0);
        fprintf(trace, "4 %x %x\n", error, bad);
    }
    fprintf(trace, "5\n");
    return fclose(trace) != 0;
}

int main(int argc, char **argv) {
    int shrink = 0, fmt = 2, fancy = 0, every = 0, i, e, n = 0; FILE *f, *info = NULL;
    static const char *names[] = { "ok", "kind", "broken", "data" };
    if (argc == 2 && !strcmp(argv[1], "ieee")) return ieee();
    if (argc == 5 && !strcmp(argv[1], "mcus")) return !(f = fopen(argv[2], "w")) || mcus(f, atoi(argv[3]), atoi(argv[4]));
    if (argc == 5 && !strcmp(argv[1], "trace")) { trace = fopen(argv[3], "w"); every = atoi(argv[4]); argv++; argc = 3; if (!trace) return 2; }
    if (argc < 3) return 2;
    for (i = 3; i < argc; i++)
        if (!strncmp(argv[i], "shrink=", 7)) shrink = atoi(argv[i] + 7) & 3; else if (!strncmp(argv[i], "fmt=", 4)) fmt = atoi(argv[i] + 4); else if (!strcmp(argv[i], "fancy")) fancy = 1;
        else if (!strcmp(argv[i], "fill")) fill = 1; else if (!strncmp(argv[i], "skip=", 5)) every = atoi(argv[i] + 5);
        else if (!strncmp(argv[i], "info=", 5)) { if (!(info = fopen(argv[i] + 5, "w"))) return 2; }
    if (!(f = fopen(argv[1], "rb"))) return 2;
    fseek(f, 0, SEEK_END); size = ftell(f); rewind(f); file = malloc(size + 1); if (fread(file, 1, size, f) != (size_t)size) return 2; fclose(f);
    if (trace) return traces(every);
    if (!(f = fopen(argv[2], "wb"))) return 2;
    while ((e = header()) >= 0) {
        if (info && e) fprintf(info, "2 %x 0 0 0 0\n", e);          // a bad header; 1: a picture; 3: one that is left out
        if (e) { printf("%s\n", names[e]); continue; }
        i = every && ++n % every == 0;
        if (info) fprintf(info, "%x %x %x %x ", i ? 3 : 1, width, height, restart_ << 16 | rgb << 3 | (parts == 3) << 2 | vs << 1 | hs);
        if (info && i) fprintf(info, "0 0\n");
        if (i) continue;
        picture(shrink, fmt, fancy);
        if (fancy) smooth();
        if (info) fprintf(info, "%x %x\n", error, bad);
        printf("%s %d x %d, %s%s, restart %d, %d MCUs drawn, %d left out\n", names[error], width, height, parts == 1 ? "grey" : rgb ? "rgb" : "colour",
            parts == 1 ? "" : hs ? vs ? " 4:2:0" : " 4:2:2" : vs ? " 4:4:0" : " 4:4:4", restart_, drawn, bad);
        fwrite(out, fmt == 1 ? 2 : 4, (size_t)((width + (1 << shrink) - 1) >> shrink) * ((height + (1 << shrink) - 1) >> shrink), f);
        free(out); if (fancy) for (i = 0; i < parts; i++) free(plane[i]);
    }
    if (info && fclose(info)) return 2;
    return fclose(f) != 0;
}
