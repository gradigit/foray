#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Every name under one folder, in one mapped file, and what changed since in memory. Call it from one thread at a time;
/// only the `stop` numbers may be written by others.
typedef struct ff_index ff_index;
typedef struct { uint64_t files, folders, names, closed, skipped, bytes; } ff_stats;      // closed: folders that wouldn't open
/// One way to spell one of the typed words. Lower case. best: 3 normal, 1 for a guess.
typedef struct { const char *text; uint32_t len; uint8_t word, best; } ff_spelling;
typedef struct { uint32_t dir, name, day; int32_t score; } ff_hit;                          // name: UINT32_MAX for the folder itself

/// Lists everything below `root` and writes `out`, whole or not at all. 0, or an errno. `held`: folders to leave shut for
/// now, with a newline after each. A folder that won't answer for a while is left shut as well, and told to `stuck`.
int ff_build(const char *root, const char *held, const char *out, uint64_t event, int threads, const volatile int32_t *stop, ff_stats *stats, void *with, void (*stuck)(void *with, const char *path));
/// For the tests: called before a folder is opened.
extern void (*ff_opening)(const char *path);
/// NULL with errno set; EFTYPE when it isn't such a file or is damaged.
ff_index *ff_open(const char *path);
void ff_close(ff_index *);
uint64_t ff_event(const ff_index *);
const char *ff_root(const ff_index *);
ff_stats ff_count(const ff_index *);
/// A folder changed. Nothing is read until ff_work, which reads for about `ms` and says how many folders are left.
void ff_changed(ff_index *, const char *path, int below);
uint32_t ff_work(ff_index *, int ms);
uint32_t ff_waiting(const ff_index *);
/// Opening this folder would wait for the person to allow it, so nothing in it is opened until it is let go. Then: whether
/// a change in it was passed over meanwhile.
int ff_hold(ff_index *, const char *path, int on);
/// How much of the index is in memory and no longer as in the file: files listed again, and folders gone.
uint64_t ff_loose(const ff_index *);
/// Writes file and changes together as a new file.
int ff_compact(const ff_index *, const char *out, uint64_t event, ff_stats *stats);
/// The best `limit`, best first. `kinds`: file endings with a newline after each, or NULL for everything, folders too.
/// Stops early, with 0, once *now is no longer `mine`.
uint32_t ff_search(ff_index *, const ff_spelling *, uint32_t n, uint32_t words, const char *kinds, uint32_t today,
                   const volatile int32_t *now, int32_t mine, uint32_t limit, ff_hit *out, uint32_t *names_of_word);
/// Gives back the memory a search keeps for the next one.
void ff_rest(ff_index *);
/// Everything in it, for the tests: folders end in a slash.
void ff_each(const ff_index *, void *with, void (*)(void *with, const char *path, uint32_t day));
size_t ff_path(const ff_index *, uint32_t dir, uint32_t name, char *out, size_t room);
#ifdef __cplusplus
}
#endif
