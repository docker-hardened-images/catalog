#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

struct Canvas { int unused; };
struct Rect { int unused; };
struct Point { int x; };
typedef int BlitList;

static int pointCount;
static int rectsRead;
static int pointsRead;
static int scans;

static unsigned int
readWord(FILE * stream) {
    /* Supply a declared size directly, without constructing a PICT file. */
    return 10 + 4 * pointCount;
}

static void
readRect(FILE * stream, struct Rect * rect) {
    ++rectsRead;
}

static void
readPoint(FILE * stream, struct Point * point) {
    assert(rectsRead == 1);
    point->x = ++pointsRead;
}

static void
scanPoly(struct Canvas * canvas, int count, struct Point points[]) {
    assert(pointsRead == count);
    for (int i = 0; i < count; ++i)
        assert(points[i].x == i + 1);
    ++scans;
}

static void
pm_error(const char * message, ...) {
    fputs(message, stderr);
    abort();
}

#define MALLOCARRAY(p, n) ((p) = malloc((n) * sizeof(*(p))))

/* The build extracts paintPoly from the patched Debian source. */
static void
#include "paint-poly.inc"

static void
check(int count, BlitList * blits, int expectedScans) {
    struct Canvas canvas = {0};
    pointCount = count;
    rectsRead = pointsRead = scans = 0;
    paintPoly(NULL, &canvas, blits, 2);
    assert(rectsRead == 1);
    assert(pointsRead == count);
    assert(scans == expectedScans);
}

int
main(void) {
    BlitList blits = 0;
    check(0, NULL, 0);
    check(0, &blits, 0);
    check(1, NULL, 1);
    check(4, NULL, 1);
    check(4, &blits, 0);
    puts("paintPoly dispatch checks passed");
    return 0;
}
