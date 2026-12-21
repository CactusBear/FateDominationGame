#include "archive_delete.hpp"
#ifdef __APPLE__
#include "archive_macos.hpp"
#endif
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>
using namespace godot;

class FateArchiveDelete : public RefCounted {
    GDCLASS(FateArchiveDelete, RefCounted);
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("identify", "approved_root", "target"), &FateArchiveDelete::identify);
        ClassDB::bind_method(D_METHOD("delete_owned", "approved_root", "target", "expected_identity"),
            &FateArchiveDelete::delete_owned);
    }
#ifdef _WIN32
    static std::wstring wide(const String &value) {
        const auto text = value.utf16();
        return std::wstring(reinterpret_cast<const wchar_t *>(text.get_data()), text.length());
    }
#endif
    static Dictionary pack(const fate::ArchiveDeleteResult &r) {
        Dictionary output;
        output["ok"] = r.ok;
        output["stage"] = String(r.stage.c_str());
        output["native_error"] = static_cast<int64_t>(r.native_error);
        output["identity"] = String(r.identity.c_str());
        output["recovery_required"] = r.recovery_required;
        return output;
    }
public:
    Dictionary identify(const String &root, const String &target) {
#ifdef _WIN32
        return pack(fate::identify_archive(wide(root), wide(target)));
#elif defined(__APPLE__)
        return pack(fate::mac::identify(fate::mac::utf8(root), fate::mac::utf8(target)));
#else
        (void)root; (void)target;
        return pack({false, "unsupported_platform", 0, "", false});
#endif
    }
    Dictionary delete_owned(const String &root, const String &target, const String &expected) {
        const auto e = expected.utf8();
#ifdef _WIN32
        return pack(fate::delete_archive(wide(root), wide(target), std::string(e.get_data(), e.length())));
#elif defined(__APPLE__)
        return pack(fate::mac::remove_owned(fate::mac::utf8(root), fate::mac::utf8(target), std::string(e.get_data(), e.length())));
#else
        (void)root; (void)target; (void)e;
        return pack({false, "unsupported_platform", 0, "", false});
#endif
    }
};

void register_fate_archive_delete() { GDREGISTER_CLASS(FateArchiveDelete); }
