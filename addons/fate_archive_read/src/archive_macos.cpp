#ifdef __APPLE__
#include "archive_macos.hpp"
#include <cerrno>
#include <fcntl.h>
#include <sstream>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

namespace fate::mac {
namespace {
struct Fd {
    int fd = -1;
    Fd() = default;
    Fd(const Fd &) = delete;
    Fd &operator=(const Fd &) = delete;
    ~Fd() { reset(-1); }
    void reset(int next) { if (fd >= 0) ::close(fd); fd = next; }
};
using Info = struct stat;
using Result = ArchiveReadResult;
Result fail(const char *code, int error = 0) { return {false, code, static_cast<unsigned long>(error), ""}; }
ArchiveDeleteResult reject(const Result &r, bool uncertain = false) {
    return {false, r.code, r.native_error, "", uncertain};
}
std::string stamp(const Info &s, bool reading) {
    // Creation time guards against inode reuse. Ownership must survive writes and renames.
    std::ostringstream text;
    text << std::hex << s.st_dev << ':' << s.st_ino << ':' << s.st_birthtimespec.tv_sec << ':' << s.st_birthtimespec.tv_nsec;
    if (reading) text << ':' << s.st_size << ':' << s.st_mtimespec.tv_sec << ':' << s.st_mtimespec.tv_nsec
                      << ':' << s.st_ctimespec.tv_sec << ':' << s.st_ctimespec.tv_nsec;
    return text.str();
}
bool valid(const std::string &path) {
    if (path.empty() || path.front() != '/' || path.back() == '/') return false;
    for (size_t start = 1; start < path.size();) {
        auto end = path.find('/', start);
        auto part = path.substr(start, end - start);
        if (part.empty() || part.back() == '.' || part.back() == ' ' || part.find_first_of("\\:<>\"|?*") != std::string::npos) return false;
        for (unsigned char c : part) if (c < 32) return false;
        if (end == std::string::npos) break;
        start = end + 1;
    }
    return true;
}
constexpr int directory_flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW;
struct File {
    Fd parent, file;
    std::string path, name;
    Info initial{};
    Result walk(Fd &dir) const {
        dir.reset(::open("/", directory_flags));
        if (dir.fd < 0) return fail("ancestor_open", errno);
        size_t start = 1;
        for (auto end = path.find('/', start); end != std::string::npos; end = path.find('/', start)) {
            int next = openat(dir.fd, path.substr(start, end - start).c_str(), directory_flags);
            if (next < 0) return fail(errno == ELOOP || errno == ENOTDIR ? "linked_ancestor" : "ancestor_open", errno);
            dir.reset(next);
            start = end + 1;
        }
        return {true, "walked", 0, ""};
    }
    Result check() const {
        Fd current;
        auto result = walk(current);
        if (!result.ok) return result;
        Info a{}, b{}, named{}, actual{};
        if (fstat(parent.fd, &a) || fstat(current.fd, &b) || fstat(file.fd, &actual) ||
                fstatat(current.fd, name.c_str(), &named, AT_SYMLINK_NOFOLLOW)) return fail("source_stat", errno);
        if (a.st_dev != b.st_dev || a.st_ino != b.st_ino || !S_ISREG(named.st_mode) || named.st_nlink != 1 ||
                actual.st_nlink != 1 || stamp(initial, true) != stamp(actual, true) || stamp(named, true) != stamp(actual, true))
            return fail("source_replaced_or_changed");
        return {true, "verified", 0, stamp(actual, true)};
    }
    Result acquire(std::string root, const std::string &source, int lock) {
        if (root.size() > 2 && root.back() == '/') root.pop_back();
        if ((root != "/" && !valid(root)) || !valid(source)) return fail("unsafe_path");
        if (root != "/" && source.compare(0, root.size() + 1, root + "/") != 0) return fail("outside_root");
        path = source;
        name = source.substr(source.rfind('/') + 1);
        auto r = walk(parent);
        if (!r.ok) return r;
        Info before{};
        if (fstatat(parent.fd, name.c_str(), &before, AT_SYMLINK_NOFOLLOW)) return fail("target_stat", errno);
        if (!S_ISREG(before.st_mode)) return fail("not_regular_file");
        if (before.st_nlink != 1) return fail("hard_linked_file");
        file.reset(openat(parent.fd, name.c_str(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | lock));
        if (file.fd < 0) return fail(lock == O_EXLOCK ? "exclusive_open" : "source_open", errno);
        if (fstat(file.fd, &initial)) return fail("source_stat", errno);
        if (!S_ISREG(initial.st_mode) || initial.st_nlink != 1 || stamp(before, false) != stamp(initial, false))
            return fail("source_replaced_or_changed");
        return check();
    }
};
}
struct Lease::State : File {};
Lease::Lease() = default;
Lease::~Lease() = default;
void Lease::close() { held.reset(); }
int64_t Lease::size() const { return held ? held->initial.st_size : 0; }
Result Lease::open(const std::string &root, const std::string &source, const std::string &expected) {
    if (held) return fail("already_open");
    auto state = std::make_unique<State>();
    auto r = state->acquire(root, source, O_SHLOCK);
    if (!r.ok) return r;
    if (!expected.empty() && expected != r.identity) return fail("source_replaced_or_changed");
    held = std::move(state);
    return {true, "opened", 0, r.identity};
}
Result Lease::verify() const { return held ? held->check() : fail("not_open"); }
Result Lease::read(int64_t offset, int64_t count, uint8_t *out) const {
    auto r = verify();
    if (!r.ok) return r;
    if (offset < 0 || count < 0 || count > size() - offset || (count && !out)) return fail("invalid_range");
    while (count > 0) {
        const auto n = pread(held->file.fd, out, count, offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return fail("read_failed", n < 0 ? errno : 0);
        out += n; offset += n; count -= n;
    }
    return verify();
}
ArchiveDeleteResult identify(const std::string &root, const std::string &source) {
    File f;
    auto r = f.acquire(root, source, 0);
    if (!r.ok) return reject(r);
    return {true, "identified", 0, stamp(f.initial, false), false};
}
ArchiveDeleteResult remove_owned(const std::string &root, const std::string &source, const std::string &expected) {
    if (expected.empty()) return reject(fail("missing_identity"));
    File f;
    auto r = f.acquire(root, source, O_EXLOCK);
    if (!r.ok) return reject(r);
    if (stamp(f.initial, false) != expected) return reject(fail("identity_changed"));
    // Darwin has no unlink-by-handle. Isolate the entry, then validate what actually moved.
    // Never unlink a replacement at the caller's path or overwrite a newly created entry.
    const int parent = f.parent.fd;
    const char *name = f.name.c_str();
    char stage[64];
    snprintf(stage, sizeof(stage), ".fate-delete-%08x%08x%08x%08x", arc4random(), arc4random(), arc4random(), arc4random());
    if (mkdirat(parent, stage, 0700)) return reject(fail("stage_create", errno));
    Fd dir;
    dir.reset(openat(parent, stage, directory_flags));
    Info info{};
    if (dir.fd < 0 || fstat(dir.fd, &info) || info.st_uid != geteuid() || (info.st_mode & 077))
        return reject(fail("stage_open", errno), true);
    r = f.check();
    if (!r.ok || renameatx_np(parent, name, dir.fd, "archive", RENAME_EXCL)) {
        if (r.ok) r = fail("stage_move", errno);
        return reject(r, unlinkat(parent, stage, AT_REMOVEDIR) != 0);
    }
    Info moved{};
    if (fstatat(dir.fd, "archive", &moved, AT_SYMLINK_NOFOLLOW) || !S_ISREG(moved.st_mode) ||
            moved.st_nlink != 1 || stamp(moved, false) != expected || moved.st_size != f.initial.st_size ||
            moved.st_mtimespec.tv_sec != f.initial.st_mtimespec.tv_sec || moved.st_mtimespec.tv_nsec != f.initial.st_mtimespec.tv_nsec)
        r = fail("identity_changed");
    else if (unlinkat(dir.fd, "archive", 0)) r = fail("stage_delete", errno);
    if (!r.ok) {
        if (renameatx_np(dir.fd, "archive", parent, name, RENAME_EXCL)) return reject(fail("restore_unconfirmed", errno), true);
        return reject(r, unlinkat(parent, stage, AT_REMOVEDIR) != 0);
    }
    if (unlinkat(parent, stage, AT_REMOVEDIR)) return reject(fail("stage_cleanup", errno), true);
    Fd current;
    r = f.walk(current);
    if (!r.ok) return reject(r, true);
    Info original{}, now{};
    if (fstat(parent, &original) || fstat(current.fd, &now) || original.st_dev != now.st_dev || original.st_ino != now.st_ino ||
            fstat(f.file.fd, &info) || info.st_nlink != 0) return reject(fail("delete_readback_unconfirmed"), true);
    if (!fstatat(current.fd, name, &info, AT_SYMLINK_NOFOLLOW)) return reject(fail("delete_readback_exists"), true);
    if (errno != ENOENT) return reject(fail("delete_readback_unconfirmed", errno), true);
    return {true, "deleted_absence_confirmed", 0, expected, false};
}
}
#endif
