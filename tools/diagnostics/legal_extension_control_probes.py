"""Embedded C++ debugger/helper sources and GDScript capability probe for R49/R53."""
from __future__ import annotations

from tools.diagnostics.native_cold_import_debug import DEBUGGER_CPP

HARDWARE_CPP = r'''
DWORD64 fate_base=0;
DWORD64 hw_points[4]{};
unsigned long long hw_sequence=0;
bool install_hw(HANDLE thread) {
    CONTEXT ctx{};ctx.ContextFlags=CONTEXT_DEBUG_REGISTERS;
    if(!GetThreadContext(thread,&ctx)){std::printf("HW_CONTEXT_ERROR %lu\n",GetLastError());return false;}
    ctx.Dr0=hw_points[0];ctx.Dr1=hw_points[1];ctx.Dr2=0;ctx.Dr3=0;ctx.Dr6=0;
    // 数据写断点在 store 完成后 trap，无执行断点的 RF/TF 恢复和重入问题。
    // DR0: write / 8 bytes；DR1: write / 4 bytes，仅正式 DLL 加载后启用。
    ctx.Dr7=(hw_points[0]?0x90001:0)|(hw_points[1]?0xd00004:0);
    if(!SetThreadContext(thread,&ctx)){std::printf("HW_INSTALL_ERROR %lu\n",GetLastError());return false;}
    return true;
}
bool hardware_event(HANDLE process,HANDLE thread,DWORD pid,DWORD tid) {
    CONTEXT ctx{};ctx.ContextFlags=CONTEXT_ALL;
    if(!GetThreadContext(thread,&ctx))return false;
    DWORD64 hits=ctx.Dr6&3;
    if(!hits)return false;
    DWORD64 doc=0;DWORD level=0xffffffff;SIZE_T got=0;
    if(!ReadProcessMemory(process,(LPCVOID)(image_base+watch_rva),&doc,sizeof(doc),&got))std::printf("HW_READ_ERROR %lu\n",GetLastError());
    if(fate_base)ReadProcessMemory(process,(LPCVOID)(fate_base+0x17a5e0),&level,sizeof(level),&got);
    for(int i=0;i<2;i++)if(hits&(DWORD64(1)<<i)) {
        std::printf("HWTRACE seq=%llu tick=%llu pid=%lu tid=%lu event=%s pc=0x%llx host_rva=0x%llx fate_rva=0x%llx doc=0x%llx level=%lu\n",
            ++hw_sequence,GetTickCount64(),pid,tid,i?"FATE_LEVEL_WRITE":"DOC_POINTER_WRITE",ctx.Rip,ctx.Rip-image_base,fate_base?ctx.Rip-fate_base:0,doc,level);
    }
    if(hw_sequence>128){std::printf("HW_RESUME_ERROR runaway trace limit\n");TerminateProcess(process,0xDEAD);}
    // 不改 EFlags/RIP/任何代码字节，直接继续已经完成写入的下一条指令。
    return true;
}
'''


def debugger_source():
    source = DEBUGGER_CPP
    begin = source.index("    if(argc<4 || argc>6)")
    end = source.index("    std::vector<wchar_t> writable", begin)
    source = source[:begin] + '    if(argc!=5)return 2;\n    watch_rva=0x66dcc10;\n    std::wstring cmd=L"\\\""+std::wstring(argv[1])+L"\\\" "+argv[4];\n' + source[end:]
    source = source.replace("int wmain(int argc,wchar_t **argv) {", HARDWARE_CPP + "\nint wmain(int argc,wchar_t **argv) {")
    start = source.index("            for(DWORD64 rva:trace_rvas)")
    end = source.index("            module(pi.hProcess", start)
    source = source[:start] + '            hw_points[0]=image_base+0x66dcc10;hw_points[1]=0;\n            if(!install_hw(threads[ev.dwThreadId]))TerminateProcess(pi.hProcess,0xDEAD);\n' + source[end:]
    start = source.index("            if(ev.u.Exception.ExceptionRecord.ExceptionCode==EXCEPTION_BREAKPOINT &&\n               breakpoints.count")
    end = source.index("            if(ev.u.Exception.ExceptionRecord.ExceptionCode==EXCEPTION_BREAKPOINT && ev.u.Exception.dwFirstChance)", start)
    source = source[:start] + '            if(ev.u.Exception.ExceptionRecord.ExceptionCode==EXCEPTION_SINGLE_STEP && ev.u.Exception.dwFirstChance && hardware_event(pi.hProcess,threads[ev.dwThreadId],ev.dwProcessId,ev.dwThreadId))break;\n' + source[end:]
    old = "case CREATE_THREAD_DEBUG_EVENT: threads[ev.dwThreadId]=ev.u.CreateThread.hThread; break;"
    assert source.count(old) == 1
    source = source.replace(old, "case CREATE_THREAD_DEBUG_EVENT: threads[ev.dwThreadId]=ev.u.CreateThread.hThread; if(!install_hw(threads[ev.dwThreadId]))TerminateProcess(pi.hProcess,0xDEAD); break;")
    old = "            if(ev.u.LoadDll.hFile)CloseHandle(ev.u.LoadDll.hFile);break;"
    new = r'''            if(modules[(DWORD64)ev.u.LoadDll.lpBaseOfDll].path.find(L"libfate_server_signals.windows.template_release.x86_64.dll")!=std::wstring::npos) {
                fate_base=(DWORD64)ev.u.LoadDll.lpBaseOfDll;
                hw_points[1]=fate_base+0x17a5e0;
                for(auto t:threads)if(!install_hw(t.second))TerminateProcess(pi.hProcess,0xDEAD);
                std::printf("HW_FATE_MODULE base=0x%llx level_storage_rva=0x17a5e0\n",fate_base);
            }
            if(ev.u.LoadDll.hFile)CloseHandle(ev.u.LoadDll.hFile);break;'''
    assert source.count(old) == 1
    source = source.replace(old, new)
    source = source.replace("    PROCESS_INFORMATION pi{};", '    PROCESS_INFORMATION pi{};\n    bool own_console=GetEnvironmentVariableW(L"R49_OWN_CONSOLE",nullptr,0)>0;\n    if(own_console){start.dwFlags|=STARTF_USESHOWWINDOW;start.wShowWindow=SW_HIDE;}')
    source = source.replace("    PROCESS_INFORMATION pi{};", '    wchar_t self_pid[32]{};swprintf_s(self_pid,L"%lu",GetCurrentProcessId());SetEnvironmentVariableW(L"R49_OWN_DEBUGGER_PID",self_pid);\n    SetConsoleCtrlHandler([](DWORD code)->BOOL{return code==CTRL_BREAK_EVENT || code==CTRL_C_EVENT;},TRUE);\n    PROCESS_INFORMATION pi{};')
    source = source.replace("DEBUG_ONLY_THIS_PROCESS|CREATE_NO_WINDOW", "DEBUG_ONLY_THIS_PROCESS|(own_console?CREATE_NEW_CONSOLE:CREATE_NO_WINDOW)")
    source = source.replace("        std::fflush(stdout);", "        if(GetTickCount64()>until && !exited && !timedout){std::printf(\"TIMEOUT owned_pid=%lu\\n\",pi.dwProcessId);TerminateProcess(pi.hProcess,0xDEAD);timedout=true;}\n        std::fflush(stdout);")
    assert "WriteProcessMemory(" not in source
    return source


HELPER_CPP = r'''
#include <windows.h>
#include <cwchar>
#include <cstdio>
static BOOL WINAPI ignore(DWORD){return TRUE;}
static bool members(DWORD engine,DWORD debugger){
    DWORD pids[16]{};DWORD n=GetConsoleProcessList(pids,16);
    bool have_engine=false,have_debugger=false,have_self=false;
    if(n<3 || n>16)return false;
    for(DWORD i=0;i<n;i++){
        if(pids[i]==engine)have_engine=true;
        else if(pids[i]==debugger)have_debugger=true;
        else if(pids[i]==GetCurrentProcessId())have_self=true;
        else return false;
    }
    std::printf("R49_CONSOLE_MEMBERS engine=%lu debugger=%lu sender=%lu count=%lu\n",engine,debugger,GetCurrentProcessId(),n);std::fflush(stdout);
    return have_engine && have_debugger && have_self;
}
int wmain(int argc,wchar_t **argv){
    if(argc==4 && !std::wcscmp(argv[1],L"--send-break")){
        DWORD engine=wcstoul(argv[2],nullptr,10),debugger=wcstoul(argv[3],nullptr,10);
        if(!engine || !debugger || !members(engine,debugger))return 5;
        if(!SetConsoleCtrlHandler(ignore,TRUE))return 2;
        if(!members(engine,debugger))return 6;
        return GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT,0)?0:3;
    }
    if(argc!=1)return 7;
    HANDLE event=CreateEventW(nullptr,TRUE,FALSE,nullptr);
    if(!event)return 4;
    WaitForSingleObject(event,INFINITE);CloseHandle(event);return 0;
}
'''

CAPABILITY_GD = '''extends SceneTree
var failures: Array[String] = []
func check(ok: bool, label: String) -> void:
    print("R49_CAP ", label, "=", ok)
    if not ok: failures.append(label)
func _initialize() -> void:
    _run.call_deferred()
func inject_break(helper: String) -> bool:
    # OS.execute 的 Windows 启动策略可另建控制台；用已读的正式 owner CREATE flags=0 继承本进程独占控制台。
    var sender = ClassDB.instantiate("FateProcessOwner")
    var sent: Dictionary = sender.spawn(helper, PackedStringArray(["--send-break", str(OS.get_process_id()), OS.get_environment("R49_OWN_DEBUGGER_PID")]))
    var pid: int = int(sent.get("pid", -1))
    var token: String = str(sent.get("token", ""))
    if pid <= 0: return false
    var until := Time.get_ticks_msec() + 5000
    while sender.state(token, pid) == 1 and Time.get_ticks_msec() < until:
        await process_frame
    var exited: bool = sender.state(token, pid) == 0
    if not exited: sender.terminate(token, pid)
    return sender.release(token, pid) and exited
func _run() -> void:
    var args := OS.get_cmdline_user_args()
    var output := args[0]
    var helper := args[1]
    for name in ["FateServerSignals", "FateProcessOwner", "FateAtomicFileReplace", "FateCollectionIdentity"]:
        check(ClassDB.class_exists(name) and ClassDB.can_instantiate(name), "registered_" + name)
    var signals = ClassDB.instantiate("FateServerSignals")
    check(signals.enable(), "signals_enable")
    var competing = ClassDB.instantiate("FateServerSignals")
    check(not competing.enable(), "signals_single_owner")
    check(await inject_break(helper), "signal_inject_owned_console")
    var request: int = 0
    var until := Time.get_ticks_msec() + 5000
    while request == 0 and Time.get_ticks_msec() < until:
        request = signals.take_request()
        if request == 0: await process_frame
    check(request == 2 and signals.take_request() == 0, "signals_break_delivery_once")
    signals.disable()
    check(signals.protect_worker(), "signals_protect_worker")
    check(await inject_break(helper), "worker_signal_inject")
    for _frame in range(10): await process_frame
    check(signals.take_request() == 0, "worker_does_not_collect")
    signals.disable()
    var owner = ClassDB.instantiate("FateProcessOwner")
    check(owner.available(), "owner_available")
    var child: Dictionary = owner.spawn(helper, PackedStringArray())
    var pid: int = int(child.get("pid", -1))
    var token: String = str(child.get("token", ""))
    check(pid > 0 and not token.is_empty(), "owner_spawn")
    if pid > 0:
        check(owner.verify(token, pid) and owner.state(token, pid) == 1, "owner_verify_running")
        check(not owner.verify("wrong-token", pid) and not owner.release(token, pid), "owner_reject_wrong_or_live_release")
        check(owner.terminate(token, pid), "owner_terminate")
        check(owner.state(token, pid) == 0, "owner_exit_observed")
        check(owner.release(token, pid) and owner.state(token, pid) == -1, "owner_release")
    var atomic = ClassDB.instantiate("FateAtomicFileReplace")
    var folder := output.get_base_dir()
    var temporary := folder.path_join("atomic-source.tmp")
    var target := folder.path_join("atomic-target.txt")
    var file := FileAccess.open(temporary, FileAccess.WRITE)
    file.store_string("r49-new"); file.close()
    file = FileAccess.open(target, FileAccess.WRITE)
    file.store_string("r49-old"); file.close()
    var result: Dictionary = atomic.replace_validated_file(temporary, target, 7)
    check(result.get("ok", false) and FileAccess.get_file_as_string(target) == "r49-new" and not FileAccess.file_exists(temporary), "atomic_replace_and_readback")
    var identity = ClassDB.instantiate("FateCollectionIdentity")
    check(identity.is_supported(str(Engine.get_version_info().get("hash", ""))), "identity_runtime_abi_gate")
    var array: Array = []; var alias: Array = array; var distinct: Array = []
    var dict: Dictionary = {}; var dalias: Dictionary = dict; var ddistinct: Dictionary = {}
    var ak: int = identity.candidate_key(array); var dk: int = identity.candidate_key(dict)
    check(ak != 0 and ak == identity.candidate_key(alias) and ak != identity.candidate_key(distinct), "identity_array_alias_distinct")
    check(dk != 0 and dk == identity.candidate_key(dalias) and dk != identity.candidate_key(ddistinct), "identity_dictionary_alias_distinct")
    array.append(1); dict["a"] = 1
    check(ak == identity.candidate_key(array) and dk == identity.candidate_key(dict), "identity_stable_after_mutation")
    signals = null; competing = null; owner = null; atomic = null; identity = null
    var report := {"failures": failures, "ok": failures.is_empty(), "owned_helper_pid": pid, "engine": Engine.get_version_info()}
    file = FileAccess.open(output, FileAccess.WRITE); file.store_string(JSON.stringify(report, "  ")); file.close()
    print("R49_CAP_RESULT ", JSON.stringify(report))
    quit(0 if failures.is_empty() else 1)
'''
