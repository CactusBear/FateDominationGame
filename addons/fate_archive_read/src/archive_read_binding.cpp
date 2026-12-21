#include "archive_read_guard.hpp"
#ifdef __APPLE__
#include "archive_macos.hpp"
#include <godot_cpp/variant/packed_byte_array.hpp>
#endif
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
using namespace godot;
void register_fate_archive_delete();

class FateArchiveReadGuard : public RefCounted {
    GDCLASS(FateArchiveReadGuard, RefCounted);
#ifdef __APPLE__
    fate::mac::Lease guard;
#else
    fate::ArchiveReadGuard guard;
#endif
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("open_read", "approved_root", "source", "expected_identity"),
            &FateArchiveReadGuard::open_read);
        ClassDB::bind_method(D_METHOD("close_read"), &FateArchiveReadGuard::close_read);
#ifdef __APPLE__
        ClassDB::bind_method(D_METHOD("verify_read"), &FateArchiveReadGuard::verify_read);
        ClassDB::bind_method(D_METHOD("read_chunk", "offset", "length"), &FateArchiveReadGuard::read_chunk);
#endif
    }
public:
    Dictionary open_read(const String &root, const String &source, const String &expected) {
        const auto e = expected.utf8();
        fate::ArchiveReadResult result;
#ifdef _WIN32
        const auto r = root.utf16();
        const auto s = source.utf16();
        result = guard.open(std::wstring(reinterpret_cast<const wchar_t *>(r.get_data()), r.length()),
            std::wstring(reinterpret_cast<const wchar_t *>(s.get_data()), s.length()),
            std::string(e.get_data(), e.length()));
#elif defined(__APPLE__)
        result = guard.open(fate::mac::utf8(root), fate::mac::utf8(source), std::string(e.get_data(), e.length()));
#else
        result = {false, "unsupported_platform", 0, ""};
#endif
        return pack(result);
    }
#ifdef __APPLE__
    Dictionary verify_read() { return pack(guard.verify()); }
    Dictionary read_chunk(int64_t offset, int64_t length) {
        PackedByteArray data;
        if (offset < 0 || offset > guard.size() || length < 0 || length > 8388608)
            return pack({false, "invalid_range", 0, ""}, data);
        const int64_t count = std::min(length, guard.size() - offset);
        if (count && data.resize(count) != OK) return pack({false, "allocation_failed", 0, ""}, PackedByteArray());
        auto result = guard.read(offset, count, count ? data.ptrw() : nullptr);
        return pack(result, result.ok ? data : PackedByteArray());
    }
    Dictionary pack(const fate::ArchiveReadResult &result, const PackedByteArray &data) {
        Dictionary output = pack(result);
        output["data"] = data;
        return output;
    }
#endif
    Dictionary pack(const fate::ArchiveReadResult &result) {
        Dictionary output;
#ifdef __APPLE__
        output["size"] = result.ok ? guard.size() : int64_t(0);
#endif
        output["ok"] = result.ok;
        output["code"] = String(result.code.c_str());
        output["native_error"] = static_cast<int64_t>(result.native_error);
        output["identity"] = String(result.identity.c_str());
        return output;
    }
    void close_read() { guard.close(); }
};

static void initialize_archive_read(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE) return;
    GDREGISTER_CLASS(FateArchiveReadGuard);
    register_fate_archive_delete();
}
extern "C" GDExtensionBool GDE_EXPORT fate_archive_read_init(
        GDExtensionInterfaceGetProcAddress get_proc_address,
        GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
    GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
    init.register_initializer(initialize_archive_read);
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
