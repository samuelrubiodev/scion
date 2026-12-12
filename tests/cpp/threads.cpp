// Thread stress test: repeats the threading part of cxx.cpp and writes to stderr which step starts, to see where it
// dies if it does. Usage: threads [rounds]
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <thread>
#include <vector>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static int test_fd_table_concurrent_stress() {
    std::atomic<bool> stop{false};
    std::atomic<int> shared_fd{-1};
    std::thread churner([&] {
        for (int i = 0; i < 200; i++) {
            int p[2];
            if (pipe(p) == 0) {
                char b = 'x';
                (void)write(p[1], &b, 1);
                shared_fd.store(p[0], std::memory_order_release);
                /* Force g_fds vector growth while readers inspect shared_fd */
                int extra[16];
                for (int k = 0; k < 16; k++) extra[k] = open("/dev/null", O_RDONLY);
                close(p[1]);
                close(p[0]);
                for (int k = 0; k < 16; k++) if (extra[k] >= 0) close(extra[k]);
            }
        }
        stop.store(true, std::memory_order_release);
    });
    std::thread reader([&] {
        struct stat st;
        char buf[16];
        char pathbuf[1024];
        while (!stop.load(std::memory_order_acquire)) {
            int fd = shared_fd.load(std::memory_order_acquire);
            if (fd >= 0) {
                (void)fstat(fd, &st);
                (void)read(fd, buf, sizeof(buf));
                (void)fcntl(fd, F_GETPATH, pathbuf);
            }
        }
    });
    churner.join();
    reader.join();
    /* Verify mmap with invalid fd fails cleanly without leaking address space */
    void *m = mmap(nullptr, 4096, PROT_READ, MAP_PRIVATE, 999999, 0);
    if (m != MAP_FAILED) {
        munmap(m, 4096);
        printf("FAIL mmap bad fd did not fail\n");
        return 1;
    }
    return 0;
}
int main(int argc, char **argv) {
    int rounds = argc > 1 ? atoi(argv[1]) : 200, fails = 0;
    for (int it = 0; it < rounds; it++) {
        fprintf(stderr, "%d:a ", it);
        std::atomic<int> cnt{0}; std::mutex mu; long total = 0;
        std::vector<std::thread> ts;
        for (int i = 0; i < 4; i++) ts.emplace_back([&, i] { for (int j = 0; j < 10000; j++) { cnt++; std::lock_guard<std::mutex> g(mu); total += i; } });
        for (auto &t : ts) t.join();
        if (!(cnt == 40000 && total == 60000)) { printf("FAIL mutex round %d\n", it); fails++; }
        fprintf(stderr, "b ");
        std::atomic<int> flag{0};
        std::thread w([&] { flag.wait(0); flag = 2; });
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
        flag = 1; flag.notify_one(); w.join();
        if (flag != 2) { printf("FAIL wait/notify round %d\n", it); fails++; }
        fprintf(stderr, "c ");
        std::thread([] { try { throw 1; } catch (int) {} }).join();
        fprintf(stderr, "d\n");
    }
    fails += test_fd_table_concurrent_stress();
    printf(fails ? "THREADS FAIL\n" : "THREADS OK\n");
    return fails;
}
