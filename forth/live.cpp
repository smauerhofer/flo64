// live.cpp: forth_tb.v with LIVE: the bench's commands come from a pipe while it runs (cardcheck.py sim). Pairs of bytes: 0 and a byte to send,
// 7 and 0 S1, 8 and n the pause after each byte, n * 10 ticks. -1: nothing now, -2: the other end has closed.
#include <poll.h>
#include <unistd.h>
extern "C" int live_get() {
    static unsigned char b[2];
    static int have = 0;
    while (have < 2) {
        struct pollfd p = {0, POLLIN, 0};
        if (poll(&p, 1, 0) <= 0) return -1;
        if (read(0, b + have, 1) <= 0) return -2;
        have++;
    }
    have = 0;
    return b[0] * 256 + b[1];
}
