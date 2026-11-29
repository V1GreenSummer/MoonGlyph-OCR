#define _POSIX_C_SOURCE 200809L

#include <stdint.h>
#include <time.h>

int64_t moonbit_ocr_monotonic_ns(void) {
  struct timespec stamp;
  if (clock_gettime(CLOCK_MONOTONIC, &stamp) != 0) {
    return -1;
  }
  return (int64_t)stamp.tv_sec * 1000000000 + stamp.tv_nsec;
}
