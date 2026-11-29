#include "archive_read_guard.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
using namespace godot;
void register_fate_archive_delete();

class FateArchiveReadGuard : public RefCounted {
    GDCLASS(FateArchiveReadGuard, RefCounted);
    fate::ArchiveReadGuard guard;
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("open_read", "approved_root", "source", "expected_identity"),
            &FateArchiveReadGuard::open_read);
        ClassDB::bind_method(D_METHOD("close_read"), &FateArchiveReadGuard::close_read);
    }
public:
    Dictionary open_read(const String &root, const String &source, const String &expected) {
        const auto r = root.utf16();
        const auto s = source.utf16();
        const auto e = expected.utf8();
        fate::ArchiveReadResult result;
#ifdef _WIN32
        result = guard.open(std::wstring(reinterpret_cast<const wchar_t *>(r.get_data()), r.length()),
            std::wstring(reinterpret_cast<const wchar_t *>(s.get_data()), s.length()),
            std::string(e.get_data(), e.length()));
#else
        result = {false, "unsupported_platform", 0, ""};
#endif
        Dictionary output;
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
