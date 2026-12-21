#pragma once
// Included only by process_owner_core.cpp. The worker runs this same extension.
#include "process_owner_core.hpp"
#include <cerrno>
#include <chrono>
#include <crt_externs.h>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <pthread.h>
#include <spawn.h>
#include <stdlib.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

namespace fate::mac_owner {
namespace {
constexpr char marker[] = "FATE_ROOM_CONTROL_FD";
constexpr int worker_fd = 3;
constexpr char start_command = 'R', stop_command = 'K';

// Never signal a PID. Only the exact child inherits the other endpoint, and
// losing the owner after startup does not authorize discarding unsaved state.
bool send_command(int fd, char command) {
    ssize_t n;
    do { n = send(fd, &command, 1, MSG_DONTWAIT); } while (n < 0 && errno == EINTR);
    return n == 1;
}
char receive_command(int fd) {
    char byte = 0;
    ssize_t n;
    do { n = recv(fd, &byte, 1, 0); } while (n < 0 && errno == EINTR);
    return n == 1 ? byte : 0;
}

// The extension is loaded before the worker scene. Keep the monitor alive
// independently of the Godot main loop, and join it before dylib unload.
struct WorkerControl {
    pthread_t monitor{};
    bool active = false;
    WorkerControl() {
        const char *value = getenv(marker);
        if (!value || strcmp(value, "3") != 0) return;
        if (unsetenv(marker) != 0 || fcntl(worker_fd, F_SETFD, FD_CLOEXEC) < 0 ||
            receive_command(worker_fd) != start_command) _exit(126);
        if (pthread_create(&monitor, nullptr, watch, nullptr) != 0) _exit(126);
        active = true;
    }
    static void *watch(void *) {
        if (receive_command(worker_fd) == stop_command) _exit(125);
        return nullptr;
    }
    ~WorkerControl() {
        if (!active) return;
        shutdown(worker_fd, SHUT_RDWR);
        pthread_join(monitor, nullptr);
        close(worker_fd);
    }
} worker_control;

struct Descriptor {
    int fd;
    ~Descriptor() { if (fd >= 0) close(fd); }
    int take() { int value = fd; fd = -1; return value; }
};

bool available() {
    Descriptor queue{kqueue()};
    return queue.fd >= 0;
}

bool spawn(const std::string &executable, const std::vector<std::string> &args,
           int64_t &pid, intptr_t &handle, int &control) {
    std::vector<char *> argv{const_cast<char *>(executable.c_str())};
    for (const auto &arg : args) argv.push_back(const_cast<char *>(arg.c_str()));
    argv.push_back(nullptr);
    std::vector<char *> env;
    for (char **p = *_NSGetEnviron(); *p; ++p) {
        if (strncmp(*p, "FATE_ROOM_CONTROL_FD=", sizeof(marker)) != 0) env.push_back(*p);
    }
    char assignment[] = "FATE_ROOM_CONTROL_FD=3";
    env.push_back(assignment);
    env.push_back(nullptr);

    Descriptor queue{kqueue()};
    int pair[2];
    if (queue.fd < 0 || fcntl(queue.fd, F_SETFD, FD_CLOEXEC) < 0 ||
        socketpair(AF_UNIX, SOCK_STREAM, 0, pair) != 0) return false;
    Descriptor parent{pair[0]}, child{pair[1]};
    // Finder launches may leave a standard stream closed. Do not let an
    // addopen action below overwrite the control socket before adddup2.
    if (child.fd <= worker_fd) {
        int moved = fcntl(child.fd, F_DUPFD_CLOEXEC, worker_fd + 1);
        if (moved < 0) return false;
        close(child.take());
        child.fd = moved;
    }
    int yes = 1;
    if (fcntl(parent.fd, F_SETFD, FD_CLOEXEC) < 0 || fcntl(child.fd, F_SETFD, FD_CLOEXEC) < 0 ||
        setsockopt(parent.fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes)) < 0) return false;
    posix_spawnattr_t attr;
    if (posix_spawnattr_init(&attr) != 0) return false;
    posix_spawn_file_actions_t actions;
    if (posix_spawn_file_actions_init(&actions) != 0) {
        posix_spawnattr_destroy(&attr);
        return false;
    }
    pid_t child_pid = -1;
    int rc = posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    for (int fd = 0; !rc && fd <= 2; ++fd) {
        if (fcntl(fd, F_GETFD) >= 0 && fd != parent.fd && fd != child.fd && fd != queue.fd)
            rc = posix_spawn_file_actions_addinherit_np(&actions, fd);
        else rc = posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", O_RDWR, 0);
    }
    if (!rc) rc = posix_spawn_file_actions_adddup2(&actions, child.fd, worker_fd);
    if (!rc) rc = posix_spawn(&child_pid, executable.c_str(), &actions, &attr, argv.data(), env.data());
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    close(child.take());
    if (rc != 0) return false;

    // Register before releasing the worker. If registration fails, EOF on the
    // startup gate aborts it before its room scene can consume configuration.
    struct kevent change{};
    EV_SET(&change, child_pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, nullptr);
    if (kevent(queue.fd, &change, 1, nullptr, 0, nullptr) < 0 ||
        !send_command(parent.fd, start_command)) {
        shutdown(parent.fd, SHUT_RDWR);
        waitpid(child_pid, nullptr, WNOHANG);
        return false;
    }
    pid = child_pid;
    handle = queue.take();
    control = parent.take();
    return true;
}

ProcessOwner::State observe(pid_t pid, int queue, bool &exited, int timeout_ms) {
    if (exited) return ProcessOwner::EXITED;
    using namespace std::chrono;
    const auto deadline = steady_clock::now() + milliseconds(timeout_ms);
    for (;;) {
        const auto remaining = duration_cast<nanoseconds>(deadline - steady_clock::now()).count();
        timespec timeout{};
        if (remaining > 0) {
            timeout.tv_sec = remaining / 1000000000;
            timeout.tv_nsec = remaining % 1000000000;
        }
        struct kevent event{};
        int n = kevent(queue, nullptr, 0, &event, 1, &timeout);
        if (n < 0 && errno == EINTR && steady_clock::now() < deadline) continue;
        if (n == 0) return ProcessOwner::RUNNING;
        if (n != 1 || (event.flags & EV_ERROR) || event.filter != EVFILT_PROC ||
            event.ident != static_cast<uintptr_t>(pid) || !(event.fflags & NOTE_EXIT)) return ProcessOwner::UNKNOWN;
        // Godot may have reaped this child already. NOTE_EXIT is the proof,
        // never ECHILD or a lookup by numeric PID. Latch the one-shot event.
        exited = true;
        while (waitpid(pid, nullptr, WNOHANG) < 0 && errno == EINTR) {}
        return ProcessOwner::EXITED;
    }
}
} // namespace
} // namespace fate::mac_owner
