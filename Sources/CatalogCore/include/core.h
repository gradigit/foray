#include <stdint.h>
#include <stddef.h>
typedef struct { uint32_t title, len, starts, nstarts, alias, naliases; } fc_entry;
typedef struct { uint32_t at, len; } fc_span;
/* first: one bit for the first letter of each alias (letter & 63). In the korean index all bits when the name itself is
   Korean: its title then says something the main index does not. */
typedef struct {
  uint32_t n; const uint64_t *mask; const fc_entry *e; const uint32_t *letters; const uint32_t *starts; const fc_span *alias; const uint64_t *first;
} fc_index;
typedef struct { const uint32_t *key; uint32_t len; uint64_t mask; const fc_span *parts; uint32_t nparts; const uint32_t *part_letters; } fc_query;
typedef struct { int64_t cost; uint32_t i; uint32_t pad; } fc_hit;
/* returns 1 and fills q if text is only ASCII letters and digits (max 64) */
int fc_ascii(const char *text, size_t len, uint32_t *key, uint64_t *mask);
/* boosts and extra may be NULL. korean: entries of names typed on the Korean layout, in item order, with their item numbers */
/* initials: the first consonants of the same entries as korean, as aliases. iq: the query, if it is only consonants, or NULL */
uint32_t fc_search(const fc_index *ix, const fc_index *korean, const uint32_t *korean_item, const fc_query *q, const fc_query *alt,
  const fc_index *initials, const fc_query *iq, const int32_t *boosts, const int32_t *extra, int32_t lead, uint32_t limit, fc_hit *best);
