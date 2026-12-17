#include <assert.h>
#include <limits.h>
#include <stdio.h>

#include "rast-rle-size.h"

int
main(void) {
    size_t capacity;
    size_t const maxRaster = INT_MAX - INT_MAX % 2;
    size_t const maxInput = SIZE_MAX / 3 * 2 + (SIZE_MAX % 3 == 2);

    assert(rleCapacity(0, &capacity) && capacity == 0);
    assert(rleCapacity(1, &capacity) && capacity == 2);
    assert(rleCapacity(2, &capacity) && capacity == 3);
    assert(rleCapacity(3, &capacity) && capacity == 5);
    assert(rleCapacity(maxRaster, &capacity) && capacity == 3221225469u);
    assert(rleCapacity(maxInput, &capacity) && capacity == SIZE_MAX);
    assert(!rleCapacity(maxInput + 1, &capacity));
    assert(!rleCapacity(SIZE_MAX, &capacity));

    assert(rleLengthFitsHeader(INT32_MAX));
    assert(!rleLengthFitsHeader((size_t)INT32_MAX + 1));

    puts("Sun raster RLE size checks: 10 passed");
    return 0;
}
