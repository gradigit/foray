#include "files.h"
#include <arm_neon.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/attr.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <unistd.h>
#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <vector>
using namespace std;
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64; typedef string_view sv;
static const u32 NONE = ~0u;
static const u64 MAGIC = 0x32303046444e4946ull;  // FIND F002
enum { HIDDEN = 1, BUILT = 2 };                  // a dot folder; a folder that programs fill

// ---- The file: folders level by level, so a parent comes before what is in it and a folder's folders stand together.
// Each folder's files stand together too. Every different name is there once: 2.9 million files had 0.94 million names.
struct Dir { u32 parent, name, file0, files, dir0, dirs, flags, self; };      // self: which folder this is, as another may take its name
struct Head { u64 magic, size, event; u32 ndir, nfile, nname, root; u64 dirs, fname, fday, off, blob, blobn; };
struct Entry { u32 name; u16 day; };

/// Large blocks go straight back to macOS. Its malloc keeps them: 250 MB after the first list.
template <class T> struct Big {
  using value_type = T; Big() = default; template <class U> Big(const Big<U> &) {}
  T *allocate(size_t n) { if (n * sizeof(T) < 1 << 20) return (T *)::operator new(n * sizeof(T)); void *p = mmap(nullptr, n * sizeof(T), PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); if (p == MAP_FAILED) throw bad_alloc(); return (T *)p; }
  void deallocate(T *p, size_t n) { if (n * sizeof(T) < 1 << 20) ::operator delete(p); else munmap(p, n * sizeof(T)); }
  template <class U> bool operator==(const Big<U> &) const { return true; }
};
template <class T> using Many = vector<T, Big<T>>; using Text = basic_string<char, char_traits<char>, Big<char>>;

// ---- Names

/// Older programs store 한 as ㅎㅏㄴ. Put together here; macOS opens a file by either spelling.
static string whole(sv s) {
  if (s.find('\xE1') == sv::npos) return string(s);
  string out; size_t i = 0; u32 open = 0; int have = 0;
  auto flush = [&] { if (have) { u32 c = open; out += char(0xE0 | c >> 12); out += char(0x80 | (c >> 6 & 63)); out += char(0x80 | (c & 63)); have = 0; } };
  while (i < s.size()) {
    u8 c = s[i]; u32 u = 0;
    if (c == 0xE1 && i + 2 < s.size()) u = (c & 15) << 12 | (s[i + 1] & 63) << 6 | (s[i + 2] & 63);
    if (have == 2 && u >= 0x11A8 && u <= 0x11C2) { open += u - 0x11A7; flush(); i += 3; continue; }
    if (have == 1 && u >= 0x1161 && u <= 0x1175) { open = 0xAC00 + ((open - 0x1100) * 21 + u - 0x1161) * 28; have = 2; i += 3; continue; }
    flush();
    if (u >= 0x1100 && u <= 0x1112) { open = u; have = 1; i += 3; continue; }
    out += s[i++];
  }
  flush(); return out;
}
struct Names {
  Text blob; Many<u32> off, table;
  static u64 hash(sv s) { u64 h = 0x9E3779B97F4A7C15ull ^ s.size(); for (u8 c : s) h = (h ^ c) * 0x100000001B3ull; return h ^ h >> 29; }
  sv at(u32 i) const { u32 e = i + 1 < off.size() ? off[i + 1] : u32(blob.size()); return sv(blob.data() + off[i], e - off[i] - 1); }
  u32 id(sv s) {
    if (off.size() * 2 >= table.size()) { Many<u32> t(max<size_t>(1024, table.size() * 2), NONE); for (u32 i = 0; i < off.size(); i++) { size_t k = hash(at(i)) & (t.size() - 1); while (t[k] != NONE) k = (k + 1) & (t.size() - 1); t[k] = i; } table.swap(t); }
    size_t k = hash(s) & (table.size() - 1); while (table[k] != NONE) { if (at(table[k]) == s) return table[k]; k = (k + 1) & (table.size() - 1); }
    table[k] = u32(off.size()); off.push_back(u32(blob.size())); blob.append(s); blob.push_back('\n'); return table[k];
  }
};

// ---- Listing a folder

struct Found { string name; bool folder; u16 day; u32 self; };
/// Folders that other programs fill and nobody looks through, keys, and packages that are one thing in Finder.
/// `in` is the folder it is in, from the root on. Of the Library only iCloud Drive is looked at.
static bool left(sv in, sv n) {
  if (in.empty() && n == "Library") return false;
  if ((in == "/Music" && (n == "Music" || n == "iTunes")) || (in == "/Movies" && n == "TV") || (in == "/Pictures" && n == "Photo Booth Library")) return true;   // macOS would ask about them, and their apps show what is in them
  if (in == "/Library") return n != "Mobile Documents";
  if (in == "/Library/Mobile Documents") return n != "com~apple~CloudDocs";
  static const unordered_set<sv> no = {"node_modules", ".git", ".build", "DerivedData", ".venv", "venv", "__pycache__", "Library", ".Trash", "Pods", ".next", ".cargo", ".rustup", ".npm", ".cache",
    ".ssh", ".gnupg", ".aws", "gcloud", ".pnpm-store", ".yarn", ".gradle", ".m2", ".tox", ".mypy_cache", ".ruff_cache", ".pytest_cache", ".turbo", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100", ".TemporaryItems"};
  static const sv packages[] = {".app", ".photoslibrary", ".musiclibrary", ".tvlibrary", ".framework", ".bundle", ".xcodeproj", ".xcassets", ".sparsebundle", ".fcpbundle", ".logicx", ".band", ".imovielibrary"};
  if (no.count(n)) return true;
  for (sv p : packages) if (n.size() > p.size() && n.substr(n.size() - p.size()) == p) return true;
  return false;
}
static u32 flags_of(sv n) { static const unordered_set<sv> built = {"target", "build", "dist", "out", "vendor", "site-packages", "third_party", "worktrees", "tmp", "temp", "logs"}; return (n[0] == '.' ? HIDDEN : 0) | (built.count(n) ? BUILT : 0); }
/// Places where something else is mounted. Only asks the system for its list: looking into one could hang.
static unordered_set<string> mounts() { struct statfs *m; unordered_set<string> out; int n = getfsstat(nullptr, 0, MNT_NOWAIT); if (n <= 0) return out; vector<struct statfs> v(n + 8); n = getfsstat(v.data(), int(v.size() * sizeof(*m)), MNT_NOWAIT); for (int i = 0; i < n; i++) out.insert(v[i].f_mntonname); return out; }
/// 0 or an errno. Never follows a link, never fetches what is only in the cloud.
static int list(const string &path, vector<char> &buf, vector<Found> &out) {
  out.clear(); int fd = open(path.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK); if (fd < 0) return errno;
  attrlist a = {}; a.bitmapcount = ATTR_BIT_MAP_COUNT; a.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FILEID; int n, bad = 0;
  while ((n = getattrlistbulk(fd, &a, buf.data(), buf.size(), 0)) > 0) {
    char *p = buf.data();
    for (int i = 0; i < n; i++) {
      u32 len; memcpy(&len, p, 4); char *f = p + 4; p += len; attribute_set_t r; memcpy(&r, f, sizeof r); f += sizeof r; if (!(r.commonattr & ATTR_CMN_NAME)) continue;
      attrreference_t nr; char *nb = f; memcpy(&nr, f, sizeof nr); f += sizeof nr; u32 type = 0; if (r.commonattr & ATTR_CMN_OBJTYPE) { memcpy(&type, f, 4); f += 4; } timespec ts = {}; if (r.commonattr & ATTR_CMN_MODTIME) { memcpy(&ts, f, sizeof ts); f += sizeof ts; } u64 self = 0; if (r.commonattr & ATTR_CMN_FILEID) memcpy(&self, f, 8);
      if (type != VDIR && type != VREG) continue;
      string name = whole(nb + nr.attr_dataoffset); if (name.empty() || name == ".DS_Store" || name.find('\n') != string::npos) continue;
      out.push_back({std::move(name), type == VDIR, u16(max<long>(0, min<long>(65535, ts.tv_sec / 86400))), u32(self ^ self >> 32)});
    }
  }
  if (n < 0) bad = errno; close(fd); return bad;
}
static void in_background() { setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF); setiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_THREAD, IOPOL_ATIME_UPDATES_OFF); }

// ---- Writing the file

/// A folder on its way into the file. Its folders: listed in `kids`, or numbered on from dir0.
struct View { u32 name, flags, self; const Entry *files; u32 nfile; const u32 *kids; u32 dir0, ndir; };
static int put(int fd, const void *p, size_t n) { const char *c = (const char *)p; while (n) { ssize_t w = write(fd, c, min<size_t>(n, 8 << 20)); if (w < 0) { if (errno == EINTR) continue; return errno; } c += w; n -= w; } return 0; }
/// `get` gives a folder's node by number, 0 being the root.
template <class G> static int save(const string &out, const string &root, u64 event, const Names &names, G get, ff_stats *st) {
  Many<Dir> D; Many<u32> fn, from; Many<u16> fd_; D.push_back({NONE, 0, 0, 0, 0, 0, 0, 0}); from.push_back(0);
  for (u32 i = 0; i < D.size(); i++) {
    const View n = get(from[i]); D[i].name = n.name; D[i].self = n.self; D[i].flags = n.flags | (i ? D[D[i].parent].flags : 0); D[i].file0 = u32(fn.size()); D[i].files = n.nfile; for (u32 k = 0; k < n.nfile; k++) { fn.push_back(n.files[k].name); fd_.push_back(n.files[k].day); }
    D[i].dir0 = u32(D.size()); D[i].dirs = n.ndir; for (u32 k = 0; k < n.ndir; k++) { D.push_back({i, 0, 0, 0, 0, 0, 0, 0}); from.push_back(n.kids ? n.kids[k] : n.dir0 + k); }
  }
  Text blob = names.blob; Many<u32> off = names.off; u32 rootAt = u32(blob.size()); blob += root; blob.push_back('\0'); blob.append(64, '\0'); blob.resize((blob.size() + 15) & ~15ull);
  if (fd_.size() & 7) fd_.resize((fd_.size() + 7) & ~7ull); u32 files = u32(fn.size()); if (fn.size() & 3) fn.resize((fn.size() + 3) & ~3ull); u32 nn = u32(off.size()); off.push_back(rootAt); while (off.size() & 3) off.push_back(rootAt);
  u32 nd = u32(D.size());
  Head h = {MAGIC, 0, event, nd, files, nn, rootAt, 0, 0, 0, 0, 0, rootAt}; u64 at = sizeof h; h.dirs = at; at += D.size() * sizeof(Dir); h.fname = at; at += fn.size() * 4; h.fday = at; at += fd_.size() * 2; h.off = at; at += off.size() * 4; h.blob = at; at += blob.size(); h.size = at;
  string tmp = out + ".new"; unlink(tmp.c_str()); int fd = open(tmp.c_str(), O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600); if (fd < 0) return errno;
  int bad = put(fd, &h, sizeof h); if (!bad) bad = put(fd, D.data(), D.size() * sizeof(Dir)); if (!bad) bad = put(fd, fn.data(), fn.size() * 4); if (!bad) bad = put(fd, fd_.data(), fd_.size() * 2); if (!bad) bad = put(fd, off.data(), off.size() * 4); if (!bad) bad = put(fd, blob.data(), blob.size());
  if (!bad && fsync(fd)) bad = errno; if (close(fd) && !bad) bad = errno; if (!bad && rename(tmp.c_str(), out.c_str())) bad = errno; if (bad) unlink(tmp.c_str());
  if (st) { st->files = files; st->folders = nd; st->names = nn; st->bytes = at; } return bad;
}

void (*ff_opening)(const char *) = nullptr;
struct Node { u32 name, flags, self, file0, files, dir0, dirs; };
struct Walk {  // outlives the walk while a thread still waits for an answer from macOS
  Many<Node> N; Many<Entry> files; Names names; mutex m; condition_variable cv; vector<pair<u32, string>> todo; vector<string> at; int busy = 0; bool done = false; u64 read = 0;
  unordered_set<string> away; int first = 0; ff_stats s = {}; size_t rootn = 0;
  void work(const volatile int32_t *stop, size_t me) {
    in_background(); vector<char> buf(1 << 17); vector<Found> es;
    for (;;) {
      pair<u32, string> j; { unique_lock l(m); cv.wait(l, [&] { return !todo.empty() || !busy || done; }); if (done || todo.empty() || *stop) { cv.notify_all(); return; } j = std::move(todo.back()); todo.pop_back(); busy++; at[me] = j.second; }
      if (ff_opening) ff_opening(j.second.c_str()); int bad = list(j.second, buf, es);
      { lock_guard l(m); if (done) return; if (bad) { s.closed++; if (!j.first) first = bad; }
        u32 file0 = u32(files.size()), dir0 = u32(N.size()); sv in = sv(j.second).substr(rootn); bool narrow = in == "/Library" || in == "/Library/Mobile Documents";
        for (auto &e : es) { if (narrow && (!e.folder || left(in, e.name))) continue; u32 id = names.id(e.name); if (!e.folder) { files.push_back({id, e.day}); continue; } u32 k = u32(N.size()); N.push_back({id, flags_of(e.name), e.self, 0, 0, 0, 0}); string p = j.second + "/" + e.name; if (left(in, e.name) || away.count(p)) s.skipped++; else todo.push_back({k, std::move(p)}); }
        Node &f = N[j.first]; f.file0 = file0; f.files = u32(files.size()) - file0; f.dir0 = dir0; f.dirs = u32(N.size()) - dir0; busy--; read++; at[me].clear(); }
      cv.notify_all();
    }
  }
};
int ff_build(const char *root, const char *held, const char *out, u64 event, int threads, const volatile int32_t *stop, ff_stats *st, void *with, void (*stuck)(void *, const char *)) {
  auto w = make_shared<Walk>(); w->away = mounts(); w->rootn = strlen(root); for (const char *p = held, *e; p && (e = strchr(p, '\n')); p = e + 1) w->away.insert(string(p, e - p));
  w->N.push_back({w->names.id("~"), 0, 0, 0, 0, 0, 0}); w->todo.push_back({0, root}); w->at.resize(64); size_t n = 0; auto more = [&] { thread([w, stop, me = n++] { w->work(stop, me); }).detach(); };
  for (int i = 0; i < max(1, min(threads, 16)); i++) more();
  { unique_lock l(w->m); u64 was = ~0ull; int quiet = 0;
    while (!*stop && !(w->todo.empty() && !w->busy)) {
      w->cv.wait_for(l, chrono::milliseconds(250), [&] { return *stop || (w->todo.empty() && !w->busy); });
      if (w->read != was) { was = w->read; quiet = 0; continue; }
      // Nothing for two seconds: every thread waits. One more for what is left, or the end
      if (++quiet < 8) continue; quiet = 0; if (w->todo.empty() || n == w->at.size()) break; more();
    }
    w->done = true; w->cv.notify_all(); if (!*stop && stuck) for (auto &p : w->at) if (!p.empty()) stuck(with, p.c_str()); }
  if (*stop) return ECANCELED; if (w->first) return w->first; if (!w->N[0].files && !w->N[0].dirs && w->busy) return EAGAIN;
  Many<Node> N; Many<Entry> files; Names names; ff_stats s; { lock_guard l(w->m); N.swap(w->N); files.swap(w->files); swap(names, w->names); s = w->s; vector<pair<u32, string>>().swap(w->todo); }
  Many<u32>().swap(names.table); int bad = save(out, root, event, names, [&](u32 i) { const Node &n = N[i]; return View{n.name, n.flags, n.self, files.data() + n.file0, n.files, nullptr, n.dir0, n.dirs}; }, &s); if (st) *st = s; return bad;
}

// ---- The index in use

struct Over { vector<Entry> files; vector<u32> dirs; };
struct ff_index {
  const char *b; size_t size; const Head *h; const Dir *D; const u32 *fn; const u16 *fd; const u32 *off; const char *blob;
  Names more;                                             // names that are not in the file
  struct New { u32 parent, name, flags, self; }; vector<New> dirs;   // folders that are not in the file, numbered on from it
  unordered_map<u32, Over> over; vector<u8> state;        // state: 1 listed again, 2 gone
  vector<pair<u32, string>> todo; unordered_set<u32> waiting; unordered_set<string> away; vector<char> buf; u64 loose = 0;
  unordered_map<string, bool> held;                       // and whether a change in it was passed over
  Many<u16> q, dq; vector<u8> gone;                     // what a search keeps
  u32 ndir() const { return h->ndir + u32(dirs.size()); }
  u32 nname() const { return h->nname + u32(more.off.size()); }
  sv name(u32 i) const { return i < h->nname ? sv(blob + off[i], off[i + 1] - off[i] - 1) : more.at(i - h->nname); }
  u32 parent(u32 d) const { return d < h->ndir ? D[d].parent : dirs[d - h->ndir].parent; }
  u32 dname(u32 d) const { return d < h->ndir ? D[d].name : dirs[d - h->ndir].name; }
  u32 flags(u32 d) const { return d < h->ndir ? D[d].flags : dirs[d - h->ndir].flags; }
  u32 self(u32 d) const { return d < h->ndir ? D[d].self : dirs[d - h->ndir].self; }
  template <class F> void kids(u32 d, F f) const { if (state[d] & 1) { auto it = over.find(d); if (it != over.end()) for (u32 k : it->second.dirs) f(k); } else if (d < h->ndir) for (u32 k = 0; k < D[d].dirs; k++) f(D[d].dir0 + k); }
  u32 find(u32 d, sv n) const { u32 r = NONE; kids(d, [&](u32 k) { if (r == NONE && !(state[k] & 2) && name(dname(k)) == n) r = k; }); return r; }
  string path(u32 d) const { vector<u32> up; for (; d; d = parent(d)) up.push_back(d); string s = blob + h->root; for (size_t i = up.size(); i--;) { s += '/'; s += name(dname(up[i])); } return s; }
};
ff_index *ff_open(const char *path) {
  int fd = open(path, O_RDONLY | O_CLOEXEC); if (fd < 0) return nullptr; struct stat s; Head h; if (fstat(fd, &s) || s.st_size < (off_t)sizeof h || pread(fd, &h, sizeof h, 0) != sizeof h) { close(fd); errno = EFTYPE; return nullptr; }
  u64 n = s.st_size; bool ok = h.magic == MAGIC && h.size == n && h.ndir && h.nname && h.dirs == sizeof h && h.dirs + u64(h.ndir) * sizeof(Dir) <= h.fname && h.fname + u64(h.nfile) * 4 <= h.fday && h.fday + u64(h.nfile) * 2 <= h.off && h.off + (u64(h.nname) + 1) * 4 <= h.blob && h.blob + h.root < n && h.blobn == h.root;
  if (!ok) { close(fd); errno = EFTYPE; return nullptr; }
  void *b = mmap(nullptr, n, PROT_READ, MAP_SHARED, fd, 0); int e = errno; close(fd); if (b == MAP_FAILED) { errno = e; return nullptr; }
  auto *x = new ff_index(); x->b = (const char *)b; x->size = n; x->h = (const Head *)b; x->D = (const Dir *)(x->b + h.dirs); x->fn = (const u32 *)(x->b + h.fname); x->fd = (const u16 *)(x->b + h.fday); x->off = (const u32 *)(x->b + h.off); x->blob = x->b + h.blob; x->state.resize(h.ndir); x->away = mounts(); return x;
}
void ff_close(ff_index *x) { if (!x) return; munmap((void *)x->b, x->size); delete x; }
u64 ff_event(const ff_index *x) { return x->h->event; }
const char *ff_root(const ff_index *x) { return x->blob + x->h->root; }
ff_stats ff_count(const ff_index *x) { ff_stats s = {}; s.files = x->h->nfile; s.folders = x->h->ndir; s.names = x->nname(); s.bytes = x->size; for (auto &[d, o] : x->over) { s.files += o.files.size(); if (d < x->h->ndir) s.files -= x->D[d].files; } s.folders += x->dirs.size(); return s; }
u64 ff_loose(const ff_index *x) { return x->loose; }
size_t ff_path(const ff_index *x, u32 d, u32 n, char *out, size_t room) { string s = x->path(d); if (n != NONE) { s += '/'; s += x->name(n); } if (s.size() >= room) return 0; memcpy(out, s.c_str(), s.size() + 1); return s.size(); }

// ---- Changes

static void drop(ff_index *x, u32 d) { vector<u32> up = {d}; while (!up.empty()) { u32 k = up.back(); up.pop_back(); x->kids(k, [&](u32 c) { if (!(x->state[c] & 2)) up.push_back(c); }); x->state[k] |= 2; x->loose += 1 + (k < x->h->ndir ? x->D[k].files : 0); } }
void ff_changed(ff_index *x, const char *path, int below) {
  string root = x->blob + x->h->root; sv p(path); while (p.size() > 1 && p.back() == '/') p.remove_suffix(1); string w = whole(p); p = w; if (p.substr(0, root.size()) != root) return; p.remove_prefix(root.size()); if (!p.empty() && p[0] != '/') return;
  const sv all = p; u32 d = 0; while (!p.empty()) { sv in = all.substr(0, all.size() - p.size()); p.remove_prefix(1); size_t e = p.find('/'); sv n = p.substr(0, e); if (left(in, n)) return; u32 k = x->find(d, n); if (k == NONE) { below = 0; break; } d = k; p = e == sv::npos ? sv() : p.substr(e); }   // a folder not known yet: what it is in has changed
  if (below) x->todo.push_back({d, "b"}); else if (x->waiting.insert(d).second) x->todo.push_back({d, ""});
}
int ff_hold(ff_index *x, const char *path, int on) { if (on) { x->held.emplace(path, false); return 0; } auto i = x->held.find(path); bool missed = i != x->held.end() && i->second; if (i != x->held.end()) x->held.erase(i); return missed; }
u32 ff_waiting(const ff_index *x) { return u32(x->todo.size()); }
u32 ff_work(ff_index *x, int ms) {
  if (x->todo.empty()) return 0;
  if (x->buf.empty()) x->buf.resize(1 << 17); in_background(); u64 end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + u64(ms) * 1000000; vector<Found> es; u32 base = x->h->ndir;
  while (!x->todo.empty() && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < end) {
    auto [d, how] = x->todo.back(); x->todo.pop_back(); x->waiting.erase(d); if (x->state[d] & 2) continue;
    string path = x->path(d); if (x->away.count(path) && d) continue; bool shut = false; for (auto &[h, missed] : x->held) if (path.size() >= h.size() && !path.compare(0, h.size(), h) && (path.size() == h.size() || path[h.size()] == '/')) shut = missed = true; if (shut) continue;
    int bad = list(path, x->buf, es); if (bad) { if ((bad == ENOENT || bad == ENOTDIR) && d) drop(x, d); continue; }
    Over o; sv in = sv(path).substr(strlen(ff_root(x))); const bool narrow = in == "/Library" || in == "/Library/Mobile Documents"; unordered_map<string, u32> was; x->kids(d, [&](u32 k) { if (!(x->state[k] & 2)) was[string(x->name(x->dname(k)))] = k; });
    // Names of the file have no table of their own; a folder usually keeps the names it had
    unordered_map<string, u32> old; if (x->state[d] & 1) { for (auto &e : x->over[d].files) old[string(x->name(e.name))] = e.name; } else if (d < base) for (u32 i = 0; i < x->D[d].files; i++) { u32 k = x->fn[x->D[d].file0 + i]; old[string(x->name(k))] = k; }
    auto id = [&](const string &n) { auto i = old.find(n); return i != old.end() ? i->second : x->h->nname + x->more.id(n); }; unordered_set<u32> still;
    for (auto &e : es) {
      if (narrow && (!e.folder || left(in, e.name))) continue;
      if (!e.folder) { o.files.push_back({id(e.name), e.day}); continue; }
      auto i = was.find(e.name); if (i != was.end() && x->self(i->second) == e.self) { o.dirs.push_back(i->second); still.insert(i->second); if (!how.empty() && !left(in, e.name)) x->todo.push_back({i->second, how}); continue; }
      u32 k = x->ndir(); u32 nm = x->h->nname + x->more.id(e.name); x->dirs.push_back({d, nm, flags_of(e.name) | x->flags(d), e.self}); x->state.push_back(1); x->over[k]; o.dirs.push_back(k); if (!left(in, e.name)) x->todo.push_back({k, "b"});
    }
    for (auto &[n, k] : was) if (!still.count(k)) drop(x, k);
    x->loose += o.files.size(); if (!(x->state[d] & 1) && d < base) x->loose += x->D[d].files; x->state[d] |= 1; x->over[d] = std::move(o);
  }
  if (x->todo.empty()) { vector<char>().swap(x->buf); vector<pair<u32, string>>().swap(x->todo); }
  return u32(x->todo.size());
}
int ff_compact(const ff_index *x, const char *out, u64 event, ff_stats *st) {
  Names names; Many<u32> to(x->nname(), NONE); auto id = [&](u32 n) { if (to[n] == NONE) to[n] = names.id(x->name(n)); return to[n]; }; vector<Entry> files; vector<u32> dirs; ff_stats s = {};
  // Every name first, in one order, because `save` writes them after the folders
  auto get = [&](u32 d) {
    files.clear(); dirs.clear(); u32 name = id(x->dname(d));
    if (x->state[d] & 1) { auto it = x->over.find(d); if (it != x->over.end()) for (auto &e : it->second.files) files.push_back({id(e.name), e.day}); } else for (u32 i = 0; i < x->D[d].files; i++) { u32 k = x->D[d].file0 + i; files.push_back({id(x->fn[k]), x->fd[k]}); }
    x->kids(d, [&](u32 k) { if (!(x->state[k] & 2)) dirs.push_back(k); }); return View{name, d ? flags_of(x->name(x->dname(d))) : 0, x->self(d), files.data(), u32(files.size()), dirs.data(), 0, u32(dirs.size())}; };
  int bad = save(out, x->blob + x->h->root, event, names, get, &s); if (st) *st = s; return bad;
}

// ---- Searching

static inline bool same(u8 t, u8 q) { return t == q || ((t ^ 32) == q && q >= 'a' && q <= 'z'); }
static inline bool same(const char *t, const char *q, u32 n) { for (u32 i = 0; i < n; i++) if (!same(u8(t[i]), u8(q[i]))) return false; return true; }
/// The next place where the first and last letter fit, 32 places at a time, then the rest.
static const char *next(const char *x, const char *end, const char *q, u32 m) {
  auto fold = [](u8 c) { return u8(c >= 'a' && c <= 'z' ? 32 : 0); }; const uint8x16_t a = vdupq_n_u8(q[0]), b = vdupq_n_u8(q[m - 1]), fa = vdupq_n_u8(fold(q[0])), fb = vdupq_n_u8(fold(q[m - 1]));
  for (; x + m + 32 <= end; x += 32) {
    auto at = [&](int k) { return vandq_u8(vceqq_u8(vorrq_u8(vld1q_u8((const u8 *)x + k), fa), a), vceqq_u8(vorrq_u8(vld1q_u8((const u8 *)x + k + m - 1), fb), b)); }; uint8x16_t r0 = at(0), r1 = at(16);
    u64 lo = vget_lane_u64(vreinterpret_u64_u8(vshrn_n_u16(vreinterpretq_u16_u8(r0), 4)), 0), hi = vget_lane_u64(vreinterpret_u64_u8(vshrn_n_u16(vreinterpretq_u16_u8(r1), 4)), 0);
    for (; lo; lo &= ~(15ull << (__builtin_ctzll(lo) & ~3))) { const char *p = x + (__builtin_ctzll(lo) >> 2); if (same(p, q, m)) return p; }
    for (; hi; hi &= ~(15ull << (__builtin_ctzll(hi) & ~3))) { const char *p = x + 16 + (__builtin_ctzll(hi) >> 2); if (same(p, q, m)) return p; }
  }
  for (; x + m <= end; x++) if (same(x, q, m)) return x; return nullptr;
}
static inline int kind(u8 c) { return c >= 0x80 ? 4 : c >= 'a' && c <= 'z' ? 1 : c >= 'A' && c <= 'Z' ? 2 : c >= '0' && c <= '9' ? 3 : 0; }
/// Whether a word starts between these two letters: rate-Limit, rateLimit, limit2, 보고서v2.
static inline bool edge(u8 a, u8 b) { int x = kind(a), y = kind(b); return x != y && !(x == 2 && y == 1); }
/// 3 a whole word, 2 the start of one, 1 inside one.
static inline int fits(sv n, size_t at, u32 m) { bool start = !at || edge(n[at - 1], n[at]), stop = at + m == n.size() || edge(n[at + m - 1], n[at + m]); return start ? (stop ? 3 : 2) : 1; }
/// Whether `q` starts here with one letter wrong, missing, doubled or swapped.
static bool nearly(const char *t, size_t n, const char *q, u32 m) {
  u32 i = 0; while (i < m && i < n && same(u8(t[i]), u8(q[i]))) i++; if (i == m) return true; if (!i) return false; u32 r = m - i - 1;
  if (n >= i + 1 + r && same(t + i + 1, q + i + 1, r)) return true; if (n >= i + r && same(t + i, q + i + 1, r)) return true; if (n >= i + 1 + m - i && same(t + i + 1, q + i, m - i)) return true;
  return i + 1 < m && n >= m && same(u8(t[i]), u8(q[i + 1])) && same(u8(t[i + 1]), u8(q[i])) && same(t + i + 2, q + i + 2, m - i - 2);
}
/// Marks each name with how well it fits each word, two bits a word.
static void mark(const char *blob, const u32 *off, u32 from, u32 to, u32 stop, const ff_spelling *w, u32 n, bool loose, u16 *q) {
  auto endof = [&](u32 i) { return (i + 1 < to ? off[i + 1] : stop) - 1; }; const char *end = blob + stop;
  for (u32 k = 0; k < n; k++) {
    auto hit = [&](u32 i, int f) { int sh = w[k].word * 2, had = q[i] >> sh & 3; if (f > had) q[i] = u16((q[i] & ~(3 << sh)) | f << sh); };
    auto scan = [&](const char *s, u32 m, auto f) { const char *x = blob + off[from]; u32 i = from; while ((x = next(x, end, s, m))) { u32 o = u32(x - blob), step = 1; while (i + step < to && off[i + step] <= o) { i += step; step *= 2; } while (step) { if (i + step < to && off[i + step] <= o) i += step; step /= 2; } u32 e = endof(i); x = f(i, o, e) ? blob + e + 1 : x + 1; } };
    const u32 m = w[k].len;
    if (!loose) { scan(w[k].text, m, [&](u32 i, u32 o, u32 e) { int f = fits(sv(blob + off[i], e - off[i]), o - off[i], m); hit(i, min<int>(f, w[k].best)); return f == 3; }); continue; }
    // One slip leaves at least half the word as it is, unless it swapped the two letters in the middle
    const u32 a = m / 2; auto check = [&](u32 i, long s, u32 e) { if (s < (long)off[i] || (s > (long)off[i] && !edge(blob[s - 1], blob[s]))) return false; if (!nearly(blob + s, e - s, w[k].text, m)) return false; hit(i, 1); return true; };
    scan(w[k].text, a, [&](u32 i, u32 o, u32 e) { return check(i, o, e); });
    scan(w[k].text + a, m - a, [&](u32 i, u32 o, u32 e) { return check(i, long(o) - a, e) || check(i, long(o) - a - 1, e) || check(i, long(o) - a + 1, e); });
    string sw(w[k].text, m); swap(sw[a - 1], sw[a]); scan(sw.data(), m, [&](u32 i, u32 o, u32 e) { return check(i, o, e); });
  }
}
u32 ff_search(ff_index *x, const ff_spelling *w, u32 n, u32 words, const char *kinds, u32 today, const volatile int32_t *now, int32_t mine, u32 limit, ff_hit *out, u32 *names_of_word) {
  const u32 nb = x->h->nname, nn = x->nname(), nd = x->ndir(), bd = x->h->ndir; if (!words || words > 8 || !limit) return 0;
  const u16 all = u16((1u << (2 * words)) - 1) & 0x5555; u32 length[8] = {}; for (u32 k = 0; k < n; k++) if (!length[w[k].word]) length[w[k].word] = w[k].len;
  vector<sv> ends; if (kinds) for (const char *p = kinds; *p;) { const char *e = strchr(p, '\n'); if (!e) break; ends.push_back(sv(p, e - p)); p = e + 1; }
  x->q.assign(nn, 0); x->dq.resize(nd); x->gone.resize(nd); u16 *q = x->q.data(); dispatch_queue_t on = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
  auto names = [&](const ff_spelling *s, u32 c, bool loose) {
    const u32 parts = 16; dispatch_apply(parts, on, ^(size_t i) { if (*now != mine) return; u32 a = u32(u64(nb) * i / parts), b = u32(u64(nb) * (i + 1) / parts); if (a < b) mark(x->blob, x->off, a, b, x->off[b], s, c, loose, q); });
    if (nn > nb) mark(x->more.blob.data(), x->more.off.data(), 0, nn - nb, u32(x->more.blob.size()), s, c, loose, q + nb); };
  auto counts = [&](u32 *c) { memset(c, 0, 32); for (u32 i = 0; i < nn; i++) if (q[i]) for (u32 k = 0; k < words; k++) c[k] += (q[i] >> 2 * k & 3) != 0; };
  auto any = [](u16 v) { return u16((v | v >> 1) & 0x5555); };
  auto best2 = [](u16 a, u16 b) { u16 hi = u16((a | b) & 0xAAAA), lo = 0; u16 ah = u16(a & 0xAAAA), bh = u16(b & 0xAAAA); u16 am = u16(~((ah ^ hi) >> 1)) & 0x5555, bm = u16(~((bh ^ hi) >> 1)) & 0x5555; lo = u16((a & am) | (b & bm)) & 0x5555; return u16(hi | lo); };   // the larger of each two bits
  vector<ff_hit> top;
  auto collect = [&] {
    u16 *dq = x->dq.data(); u8 *gone = x->gone.data(); const u8 *st = x->state.data();
    for (u32 d = 0; d < nd; d++) { u32 p = x->parent(d); if (!d) { dq[0] = 0; gone[0] = 0; continue; } dq[d] = best2(dq[p], q[x->dname(d)]); gone[d] = (st[d] & 2) || gone[p]; }
    if (*now != mine) return; const u32 parts = 16; vector<vector<ff_hit>> T(parts); auto *tp = T.data(); const size_t keep = size_t(limit) * 4;
    auto worse = [](const ff_hit &a, const ff_hit &b) { return a.score != b.score ? a.score > b.score : a.day != b.day ? a.day > b.day : a.dir != b.dir ? a.dir < b.dir : a.name < b.name; };
    dispatch_apply(parts, on, ^(size_t part) {
      if (*now != mine) return; auto &h = tp[part];
      auto score = [&](u32 d, u32 name, u32 day, u16 own, u16 above) {
        sv t = x->name(name); u32 flags = x->flags(d); int s = 0; u32 letters = 0; static const int in[4] = {0, 45, 80, 100}, over[4] = {0, 8, 26, 34};
        for (u32 k = 0; k < words; k++) { int a = own >> 2 * k & 3, b = above >> 2 * k & 3; if (in[a] >= over[b]) { s += in[a]; letters += length[k]; } else s += over[b]; }
        size_t dot = t.rfind('.'); size_t stem = dot == sv::npos || !dot || t.size() - dot > 6 ? t.size() : dot; s = s * 100 / int(words) + int(60 * 100 * min<size_t>(letters, stem) / stem);
        int depth = 0; for (u32 p = d; p && depth < 12; p = x->parent(p)) depth++; s -= depth * 150; if (flags & HIDDEN) s -= 6000; if (flags & BUILT) s -= 3000; if (t[0] == '.') s -= 1500;
        u32 age = today > day ? today - day : 0; s += age < 2 ? 2500 : age < 8 ? 2000 : age < 31 ? 1400 : age < 181 ? 700 : age < 366 ? 300 : 0; return s; };
      auto add = [&](ff_hit v) { if (h.size() < keep) { h.push_back(v); push_heap(h.begin(), h.end(), worse); } else if (worse(v, h.front())) { pop_heap(h.begin(), h.end(), worse); h.back() = v; push_heap(h.begin(), h.end(), worse); } };
      auto wanted = [&](u32 name) { if (ends.empty()) return true; sv t = x->name(name); for (sv e : ends) if (t.size() > e.size() + 1 && t[t.size() - e.size() - 1] == '.' && same(t.data() + t.size() - e.size(), e.data(), u32(e.size()))) return true; return false; };
      auto folder = [&](u32 d, const u32 *fn, const u16 *fd, const Entry *es, u32 c) {
        if (gone[d]) return; u16 up = any(dq[d]);
        if (d && !kinds) { u16 own = q[x->dname(d)]; if (own && up == all) add({d, NONE, 0, score(x->parent(d), x->dname(d), 0, own, dq[x->parent(d)]) + 1200}); }
        for (u32 i = 0; i < c; i++) { u32 nm = es ? es[i].name : fn[i]; u16 own = q[nm]; if (own && (any(own) | up) == all && wanted(nm)) { u32 day = es ? es[i].day : fd[i]; add({d, nm, day, score(d, nm, day, own, dq[d])}); } } };
      for (u32 d = u32(u64(nd) * part / parts), e = u32(u64(nd) * (part + 1) / parts); d < e; d++) {
        if (!(d & 4095) && *now != mine) return;
        if (st[d] & 1) { auto it = x->over.find(d); if (it != x->over.end()) folder(d, nullptr, nullptr, it->second.files.data(), u32(it->second.files.size())); }
        else if (d < bd) folder(d, x->fn + x->D[d].file0, x->fd + x->D[d].file0, nullptr, x->D[d].files); } });
    top.clear(); for (auto &h : T) top.insert(top.end(), h.begin(), h.end()); sort(top.begin(), top.end(), worse);
  };
  names(w, n, false); if (*now != mine) return 0; u32 c[8]; counts(c); if (names_of_word) memcpy(names_of_word, c, 4 * words); collect(); if (*now != mine) return 0;
  if (top.size() < 5) {  // a slip in a word that hardly any name holds
    vector<ff_spelling> s; for (u32 k = 0; k < n; k++) if (w[k].best == 3 && w[k].len >= 5 && c[w[k].word] < 20 && u8(w[k].text[0]) < 0x80) s.push_back(w[k]);
    if (!s.empty()) { names(s.data(), u32(s.size()), true); if (*now != mine) return 0; collect(); if (*now != mine) return 0; } }
  // The same name again and again, as in copies of a project: three of them, then the others
  unordered_map<u32, int> seen; vector<ff_hit> late; u32 k = 0; for (auto &h : top) { u32 nm = h.name == NONE ? x->dname(h.dir) : h.name; if (++seen[nm] > 3) late.push_back(h); else if (k < limit) out[k++] = h; } for (auto &h : late) if (k < limit) out[k++] = h;
  return k;
}
void ff_each(const ff_index *x, void *with, void (*f)(void *, const char *, uint32_t)) {
  vector<u32> up = {0}; while (!up.empty()) { u32 d = up.back(); up.pop_back(); string p = x->path(d); f(with, (p + "/").c_str(), 0); auto one = [&](u32 n, u32 day) { f(with, (p + "/" + string(x->name(n))).c_str(), day); };
    if (x->state[d] & 1) { auto it = x->over.find(d); if (it != x->over.end()) for (auto &e : it->second.files) one(e.name, e.day); } else for (u32 i = 0; i < x->D[d].files; i++) one(x->fn[x->D[d].file0 + i], x->fd[x->D[d].file0 + i]);
    x->kids(d, [&](u32 k) { if (!(x->state[k] & 2)) up.push_back(k); }); } }
void ff_rest(ff_index *x) { Many<u16>().swap(x->q); Many<u16>().swap(x->dq); vector<u8>().swap(x->gone); }
