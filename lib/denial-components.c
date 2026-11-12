/* Edge-mask components; identical thresholds/connectivity to legacy detector.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  int x0, y0, x1, y1;
} Rect;
static int area_cmp(const void *a, const void *b) {
  const Rect *x = a, *y = b;
  int ax = (x->x1 - x->x0) * (x->y1 - x->y0),
      ay = (y->x1 - y->x0) * (y->y1 - y->y0);
  return (ay > ax) - (ay < ax);
}
int main(int argc, char **argv) {
  if (argc != 3)
    return 2;
  char *end;
  long wl = strtol(argv[1], &end, 10);
  if (*end || wl < 3 || wl > 8192)
    return 2;
  long hl = strtol(argv[2], &end, 10);
  if (*end || hl < 3 || hl > 8192 || wl * hl > 16777216)
    return 2;
  int w = (int)wl, h = (int)hl;
  size_t n = (size_t)w * h;
  uint8_t *raw = malloc(n), *mask = calloc(n, 1), *tmp = calloc(n, 1),
          *seen = calloc(n, 1);
  int *stack = malloc(n * sizeof(int));
  Rect *rects = malloc(n / 400 * sizeof(Rect));
  if (!raw || !mask || !tmp || !seen || !stack || !rects)
    return 1;
  if (fread(raw, 1, n, stdin) != n)
    return 2;
  for (int y = 1; y < h - 1; y++)
    for (int x = 1; x < w - 1; x++)
      mask[y * w + x] = raw[y * w + x] > 28;
  for (int it = 0; it < 3; it++) {
    memset(tmp, 0, n);
    for (int y = 1; y < h - 1; y++)
      for (int x = 1; x < w - 1; x++) {
        int j = y * w + x;
        tmp[j] =
            mask[j] || mask[j - 1] || mask[j + 1] || mask[j - w] || mask[j + w];
      }
    uint8_t *swap = mask;
    mask = tmp;
    tmp = swap;
  }
  int count = 0;
  for (int sy = 0; sy < h; sy += 4)
    for (int sx = 0; sx < w; sx += 4) {
      int i = sy * w + sx;
      if (!mask[i] || seen[i])
        continue;
      size_t top = 0;
      stack[top++] = i;
      seen[i] = 1;
      Rect r = {sx, sy, sx, sy};
      int pixels = 0;
      while (top) {
        int j = stack[--top], y = j / w, x = j % w;
        pixels++;
        if (x < r.x0)
          r.x0 = x;
        if (x > r.x1)
          r.x1 = x;
        if (y < r.y0)
          r.y0 = y;
        if (y > r.y1)
          r.y1 = y;
        for (int dy = -1; dy <= 1; dy++)
          for (int dx = -1; dx <= 1; dx++) {
            int nx = x + dx, ny = y + dy;
            if (nx >= 0 && nx < w && ny >= 0 && ny < h) {
              int k = ny * w + nx;
              if (mask[k] && !seen[k]) {
                seen[k] = 1;
                stack[top++] = k;
              }
            }
          }
      }
      if (pixels > 400) {
        r.x0 *= 4;
        r.y0 *= 4;
        r.x1 = (r.x1 + 1) * 4;
        r.y1 = (r.y1 + 1) * 4;
        rects[count++] = r;
      }
    }
  qsort(rects, count, sizeof(Rect), area_cmp);
  int merged = 0;
  for (int i = 0; i < count; i++) {
    Rect r = rects[i];
    int placed = 0;
    for (int j = 0; j < merged; j++) {
      Rect *m = &rects[j];
      if (!(r.x1 < m->x0 - 20 || r.x0 > m->x1 + 20 || r.y1 < m->y0 - 20 ||
            r.y0 > m->y1 + 20)) {
        if (r.x0 < m->x0)
          m->x0 = r.x0;
        if (r.y0 < m->y0)
          m->y0 = r.y0;
        if (r.x1 > m->x1)
          m->x1 = r.x1;
        if (r.y1 > m->y1)
          m->y1 = r.y1;
        placed = 1;
        break;
      }
    }
    if (!placed)
      rects[merged++] = r;
  }
  putchar('[');
  for (int i = 0; i < merged; i++) {
    Rect r = rects[i];
    printf("%s[%d,%d,%d,%d]", i ? "," : "", r.x0, r.y0, r.x1, r.y1);
  }
  puts("]");
  free(raw);
  free(mask);
  free(tmp);
  free(seen);
  free(stack);
  free(rects);
  return 0;
}
