// Frame clock for offline capture of the Linux build (LD_PRELOAD).
//
// A software rasterizer draws a 1080p frame of DRENOVAR in seconds, so a recording is written
// frame by frame (--write-movie --fixed-fps). The engine then steps animation by 1/fps a frame,
// but everything the game times with the system clock (marches, build timers, request timeouts)
// would still run at wall speed. This shim gives the game executable (and only it: Mesa, libc
// and the X client keep the real clock) a clock that the capture director advances by exactly
// one frame per drawn frame.
//
// VCLOCK_FILE names a 16-byte file: int64 active, int64 virtual nanoseconds (little endian).
// While active is 0 the real clock is returned. On the first read with active = 1 the real
// clocks are sampled once; from then on every clock is that sample plus the virtual nanoseconds.
//
//   gcc -O2 -shared -fPIC -o vclock.so vclock.c -ldl
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <link.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

static int (*real_clock_gettime)(clockid_t, struct timespec *);
static volatile int64_t *shared;
static uintptr_t exe_lo, exe_hi;
static struct timespec anchor_real, anchor_mono;
static volatile int anchored;   // 0 none, 1 in progress, 2 done

static int find_exe(struct dl_phdr_info *info, size_t size, void *data) {
	(void)size; (void)data;
	for (int i = 0; i < info->dlpi_phnum; i++) {
		const ElfW(Phdr) *p = &info->dlpi_phdr[i];
		if (p->p_type != PT_LOAD) continue;
		uintptr_t lo = info->dlpi_addr + p->p_vaddr, hi = lo + p->p_memsz;
		if (!exe_lo || lo < exe_lo) exe_lo = lo;
		if (hi > exe_hi) exe_hi = hi;
	}
	return 1;   // the first entry is the executable itself
}

__attribute__((constructor)) static void setup(void) {
	real_clock_gettime = dlsym(RTLD_NEXT, "clock_gettime");
	const char *path = getenv("VCLOCK_FILE");
	if (!path) return;
	int fd = open(path, O_RDONLY);
	if (fd < 0) return;
	void *map = mmap(NULL, 16, PROT_READ, MAP_SHARED, fd, 0);
	close(fd);
	if (map == MAP_FAILED) return;
	dl_iterate_phdr(find_exe, NULL);
	shared = map;
}

static int virtual_for(void *caller) {
	if (!shared || !shared[0]) return 0;
	uintptr_t at = (uintptr_t)caller;
	if (at < exe_lo || at >= exe_hi) return 0;
	if (anchored != 2) {
		if (__sync_bool_compare_and_swap(&anchored, 0, 1)) {
			real_clock_gettime(CLOCK_REALTIME, &anchor_real);
			real_clock_gettime(CLOCK_MONOTONIC, &anchor_mono);
			anchored = 2;
		} else {
			while (anchored != 2) usleep(50);
		}
	}
	return 1;
}

static void shifted(const struct timespec *anchor, struct timespec *out) {
	int64_t ns = (int64_t)anchor->tv_sec * 1000000000LL + anchor->tv_nsec + shared[1];
	out->tv_sec = ns / 1000000000LL;
	out->tv_nsec = ns % 1000000000LL;
}

int clock_gettime(clockid_t id, struct timespec *ts) {
	if (!real_clock_gettime) real_clock_gettime = dlsym(RTLD_NEXT, "clock_gettime");
	if (ts && virtual_for(__builtin_return_address(0))) {
		switch (id) {
			case CLOCK_REALTIME: case CLOCK_REALTIME_COARSE:
				shifted(&anchor_real, ts); return 0;
			case CLOCK_MONOTONIC: case CLOCK_MONOTONIC_RAW: case CLOCK_MONOTONIC_COARSE: case CLOCK_BOOTTIME:
				shifted(&anchor_mono, ts); return 0;
			default: break;
		}
	}
	return real_clock_gettime(id, ts);
}

int gettimeofday(struct timeval *tv, void *tz) {
	(void)tz;
	struct timespec ts;
	if (virtual_for(__builtin_return_address(0))) shifted(&anchor_real, &ts);
	else {
		if (!real_clock_gettime) real_clock_gettime = dlsym(RTLD_NEXT, "clock_gettime");
		real_clock_gettime(CLOCK_REALTIME, &ts);
	}
	if (tv) { tv->tv_sec = ts.tv_sec; tv->tv_usec = ts.tv_nsec / 1000; }
	return 0;
}

time_t time(time_t *out) {
	struct timespec ts;
	if (virtual_for(__builtin_return_address(0))) shifted(&anchor_real, &ts);
	else {
		if (!real_clock_gettime) real_clock_gettime = dlsym(RTLD_NEXT, "clock_gettime");
		real_clock_gettime(CLOCK_REALTIME, &ts);
	}
	if (out) *out = ts.tv_sec;
	return ts.tv_sec;
}
