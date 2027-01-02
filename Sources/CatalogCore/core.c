#include "core.h"
#include <string.h>
#define NONE INT64_MAX
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define MAX(a, b) ((a) > (b) ? (a) : (b))
static inline int same(const uint32_t *a, const uint32_t *b, uint32_t n) { for (uint32_t i = 0; i < n; i++) if (a[i] != b[i]) return 0; return 1; }
static int one_edit(const uint32_t *a, uint32_t n, const uint32_t *b, uint32_t m) {
  if (n > m) { const uint32_t *t = a; a = b; b = t; uint32_t k = n; n = m; m = k; }
  for (uint32_t i = 0; i < n; i++) if (a[i] != b[i]) {
    if (m > n) return n - i == m - i - 1 && same(a + i, b + i + 1, n - i);
    if (same(a + i + 1, b + i + 1, n - i - 1)) return 1;
    return i + 1 < n && a[i] == b[i + 1] && b[i] == a[i + 1] && same(a + i + 2, b + i + 2, n - i - 2);
  }
  return 1;
}
static int64_t title_cost(const fc_index *x, const fc_entry *e, const fc_query *Q, uint64_t missing) {
  const uint32_t *q = Q->key, *t = x->letters + e->title, *s = x->starts + e->starts; const uint32_t n = Q->len, m = e->len;
  const int64_t length = MIN(49, m);
  if (!missing && m >= n) {
    int prefix = same(q, t, n);
    if (prefix) return m == n ? 200 : 300 + length;
    if (n > 1 && n <= e->nstarts) { uint32_t k = 0; while (k < n && q[k] == t[s[k]]) k++; if (k == n) return 400 + length; }
    if (n > 1) {
      for (uint32_t k = 1; k < e->nstarts; k++) if (m - s[k] >= n && same(t + s[k], q, n)) return 500 + length;
      if (Q->nparts > 1) {
        uint32_t p = 0;
        for (; p < Q->nparts; p++) { fc_span a = Q->parts[p]; uint32_t k = 0; for (; k < e->nstarts; k++) if (m - s[k] >= a.len && same(t + s[k], Q->part_letters + a.at, a.len)) break; if (k == e->nstarts) break; }
        if (p == Q->nparts) return 600 + length;
      }
    }
    int64_t first = -1; uint32_t j = 0;
    for (uint32_t i = 0; i < m; i++) if (t[i] == q[j]) {
      if (!j) first = i;
      if (++j == n) { int64_t gap = i - first + 1 - j; if (!gap) return 700 + MIN(first, 49) + length; if (n < 3 && gap > 3) return NONE; return 1000 + gap * 4 + first + length; }
    }
  }
  if (n >= 4 && (m > n ? m - n : n - m) <= 1 && one_edit(q, n, t, m)) return 900 + length;
  return NONE;
}
static inline int64_t cost(const fc_index *x, uint32_t i, const fc_query *q) {
  const fc_entry *e = x->e + i;
  if (x->first[i] >> (q->key[0] & 63) & 1) {
    int pre = 0;
    for (uint32_t k = 0; k < e->naliases; k++) { fc_span a = x->alias[e->alias + k]; if (a.len >= q->len && same(x->letters + a.at, q->key, q->len)) { if (a.len == q->len) return 0; pre = 1; } }
    if (pre) return 100;
  }
  uint64_t missing = q->mask & ~x->mask[i];
  if (missing && (q->len < 4 || (missing & (missing - 1)))) return NONE;
  return title_cost(x, e, q, missing);
}
typedef struct { fc_hit *best; uint32_t n, limit; const int32_t *boosts, *extra; int32_t lead; } sink;
static inline void put(sink *s, int64_t c, uint32_t i) {
  if (s->n == s->limit && s->best[s->limit - 1].cost <= c) return;
  uint32_t lo = 0, hi = s->n; while (lo < hi) { uint32_t mid = (lo + hi) / 2; if (s->best[mid].cost <= c) lo = mid + 1; else hi = mid; }
  if (s->n == s->limit) s->n--;
  memmove(s->best + lo + 1, s->best + lo, (s->n - lo) * sizeof(fc_hit)); s->best[lo] = (fc_hit){c, i, 0}; s->n++;
}
static inline void insert(sink *s, int64_t raw, uint32_t i) {
  int64_t x = s->extra ? s->extra[i] : INT32_MIN; int has = s->extra && x != INT32_MIN;
  if (raw == 0 || (raw < 1000 && (has ? x : 0) >= s->lead)) { put(s, raw == 0 ? INT64_MIN / 2 : -(has ? x : 0) * 10000 + raw, i); return; }
  int64_t c = raw;
  if (s->boosts || s->extra) {
    c = raw * 100 + 40; int64_t b = s->boosts ? s->boosts[i] : 0; if (has) b = MIN(99, b + MIN(99, x));
    if (raw >= 300) { int64_t f = raw < 350 ? 300 : raw < 400 ? 350 : raw / 100 * 100; c = MAX(f * 100, raw * 100 - b * 100) - b + 40; } else c -= b;
  }
  put(s, c, i);
}
int fc_ascii(const char *t, size_t n, uint32_t *key, uint64_t *mask) {
  if (!n || n > 64) return 0; uint64_t m = 0;
  for (size_t i = 0; i < n; i++) { uint8_t c = t[i]; if (c >= 'A' && c <= 'Z') c += 32; if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))) return 0; key[i] = c; m |= 1ull << (c & 63); }
  *mask = m; return 1;
}
uint32_t fc_search(const fc_index *ix, const fc_index *ko, const uint32_t *item, const fc_query *q, const fc_query *alt,
  const fc_index *initials, const fc_query *iq, const int32_t *boosts, const int32_t *extra, int32_t lead, uint32_t limit, fc_hit *best) {
  sink s = {best, 0, limit, boosts, extra, lead}; const uint32_t n = ix->n;
  if (alt && !ko->n && q->len < 4) { for (uint32_t i = 0; i < n; i++) { int64_t c = cost(ix, i, alt); if (c < 1000) insert(&s, c < 400 ? 350 + c / 10 : c + 50, i); } return s.n; }
  if (!alt) {
    /* Most names lack a typed letter. Test 8 at a time and look closely only at the rest. */
    const uint64_t m = q->mask, k0 = q->key[0] & 63; const int fuzzy = q->len >= 4; uint32_t next = 0;
    for (uint32_t at = 0; at < n; at += 64) {
      uint32_t k = MIN(64, n - at); uint64_t live = 0;
      if (fuzzy) for (uint32_t j = 0; j < k; j++) { uint64_t g = m & ~ix->mask[at + j]; live |= (uint64_t)(((g & (g - 1)) == 0) | (ix->first[at + j] >> k0 & 1)) << j; }
      else for (uint32_t j = 0; j < k; j++) live |= (uint64_t)(((m & ~ix->mask[at + j]) == 0) | (ix->first[at + j] >> k0 & 1)) << j;
      for (uint32_t w = next; w < ko->n && item[w] < at + k; w++) live |= (ko->first[w] >> k0 & 1) << (item[w] - at);
      while (live) {
        uint32_t i = at + __builtin_ctzll(live); live &= live - 1; int64_t c = cost(ix, i, q);
        while (next < ko->n && item[next] < i) next++;
        if (next < ko->n && item[next] == i) { if (c >= 400 && (ko->first[next] >> k0 & 1)) { int64_t p = cost(ko, next, q); if (p < 700) c = MIN(c, q->len < 3 ? 980 : p < 400 ? 350 + p / 10 : p + 50); } next++; }
        if (c != NONE) insert(&s, c, i);
      }
      while (next < ko->n && item[next] < at + k) next++;
    }
    return s.n;
  }
  for (uint32_t i = 0, next = 0; i < n; i++) {
    int64_t c = cost(ix, i, q); int tr = next < ko->n && item[next] == i;
    if (c >= 400) { int64_t p = tr ? cost(ko, next, alt) : cost(ix, i, alt); if (p < (tr ? 700 : 1000)) c = MIN(c, p < 400 ? 350 + p / 10 : p + 50); }
    if (iq && tr && c > 395 && cost(initials, next, iq) <= 100) c = 395;
    next += tr; if (c != NONE) insert(&s, c, i);
  }
  return s.n;
}
