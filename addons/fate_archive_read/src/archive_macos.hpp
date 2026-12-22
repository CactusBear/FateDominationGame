#pragma once
#ifdef __APPLE__
#include "archive_delete.hpp"
#include "archive_read_guard.hpp"
#include <algorithm>
#include <cstdint>

namespace fate::mac {
template<class String> std::string utf8(const String &input) {
    const auto bytes = input.utf8();
    return std::string(bytes.get_data(), bytes.length());
}

class Lease {
    struct State;
    std::unique_ptr<State> held;
public:
    Lease();
    ~Lease();
    ArchiveReadResult open(const std::string &root, const std::string &source, const std::string &expected);
    ArchiveReadResult verify() const;
    ArchiveReadResult read(int64_t offset, int64_t count, uint8_t *out) const;
    int64_t size() const;
    void close();
};
ArchiveDeleteResult identify(const std::string &root, const std::string &source);
ArchiveDeleteResult remove_owned(const std::string &root, const std::string &source, const std::string &expected);
}
#endif
