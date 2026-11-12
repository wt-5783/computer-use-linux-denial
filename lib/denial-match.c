/* Sparse pixel template registration; never rescale a client's capture. */
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

static double error(const uint8_t *s, int sw, int sh, const uint8_t *c, int cw,
                    int ch, int ox, int oy, double cutoff) {
  double sum = 0;
  int points = 0;
  for (int i = 0; i < 192; i++) {
    int x = cw / 10 + (int)(((int64_t)i * 7919) % (cw * 8 / 10));
    int y = ch / 10 + (int)(((int64_t)i * 104729) % (ch * 8 / 10));
    int sx = ox + x, sy = oy + y;
    if (sx < 0 || sx >= sw || sy < 0 || sy >= sh)
      return 256;
    const uint8_t *a = s + ((size_t)sy * sw + sx) * 3;
    const uint8_t *b = c + ((size_t)y * cw + x) * 3;
    for (int k = 0; k < 3; k++)
      sum += abs((int)a[k] - b[k]);
    points++;
    /* Nonnegative remaining terms cannot improve below the cutoff. */
    if (sum > cutoff * 192 * 3)
      return 256;
  }
  return sum / (points * 3);
}

/* out: x, y, score, runner-up score; caller owns all buffers. */
int denial_match(const uint8_t *s, int sw, int sh, const uint8_t *c, int cw,
                 int ch, double out[4]) {
  if (sw < 1 || sh < 1 || cw < 16 || ch < 16 || cw > sw * 2 || ch > sh * 2)
    return 0;
  int minx = -cw / 12, miny = -ch / 12;
  int maxx = sw - cw + cw / 12, maxy = sh - ch + ch / 12;
  if (maxx < minx || maxy < miny)
    return 0;
  int nx = (maxx - minx) / 4 + 1, ny = (maxy - miny) / 4 + 1;
  size_t n = (size_t)nx * ny;
  if (n > 16777216)
    return 0;
  float *scores = malloc(n * sizeof(float));
  if (!scores)
    return 0;
  double best = 256;
  int bx = 0, by = 0;
  for (int yi = 0; yi < ny; yi++)
    for (int xi = 0; xi < nx; xi++) {
      int x = minx + xi * 4, y = miny + yi * 4;
      double d = error(s, sw, sh, c, cw, ch, x, y, 24);
      scores[(size_t)yi * nx + xi] = (float)d;
      if (d < best) {
        best = d;
        bx = x;
        by = y;
      }
    }
  double second = 256;
  for (int yi = 0; yi < ny; yi++)
    for (int xi = 0; xi < nx; xi++) {
      int x = minx + xi * 4, y = miny + yi * 4;
      double d = scores[(size_t)yi * nx + xi];
      if ((abs(x - bx) > 24 || abs(y - by) > 24) && d < second)
        second = d;
    }
  free(scores);
  int rx = bx, ry = by;
  for (int y = by - 4; y <= by + 4; y++)
    for (int x = bx - 4; x <= bx + 4; x++) {
      double d = error(s, sw, sh, c, cw, ch, x, y, best);
      if (d < best) {
        best = d;
        rx = x;
        ry = y;
      }
    }
  out[0] = rx;
  out[1] = ry;
  out[2] = best;
  out[3] = second;
  return 1;
}

int denial_refine(const uint8_t *s, int sw, int sh, const uint8_t *c, int cw,
                  int ch, double out[4]) {
  int bx = (int)out[0], by = (int)out[1], rx = bx, ry = by;
  double best = 256;
  for (int y = by - 5; y <= by + 5; y++)
    for (int x = bx - 5; x <= bx + 5; x++) {
      double d = error(s, sw, sh, c, cw, ch, x, y, best);
      if (d < best) {
        best = d;
        rx = x;
        ry = y;
      }
    }
  out[0] = rx;
  out[1] = ry;
  out[2] = best;
  return 1;
}
