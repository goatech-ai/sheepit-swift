// Sheepit SDK — the loaded-image list, kept ahead of time so the signal handler never asks dyld.
//
// `_dyld_image_count`, `_dyld_get_image_name` and `_dyld_get_image_header` are not documented
// async-signal-safe and can take dyld's lock, which a crash during an image load already holds.
// The list is filled outside the handler (install time, plus a dyld add-image callback for
// images loaded later) into a fixed-capacity static array: no heap, no locks, an atomic count.
// The handler only reads it.

#include "sheepit_crash_internal.h"

#if defined(__APPLE__)

#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <mach-o/dyld.h>

typedef struct {
    char name[SHEEPIT_SNAPSHOT_NAME_MAX];
    const struct mach_header *header;
} snapshot_entry_t;

static snapshot_entry_t s_entries[SHEEPIT_SNAPSHOT_CAPACITY];
static _Atomic uint8_t s_ready[SHEEPIT_SNAPSHOT_CAPACITY];  // entry fully written, image still mapped
static _Atomic uint32_t s_reserved = 0;                      // slots handed out; may pass the capacity
static pthread_once_t s_once = PTHREAD_ONCE_INIT;

static void on_add_image(const struct mach_header *header, intptr_t slide) {
    (void)slide;
    if (!header) return;
    uint32_t i = atomic_fetch_add_explicit(&s_reserved, 1, memory_order_relaxed);
    if (i >= SHEEPIT_SNAPSHOT_CAPACITY) return;  // reported as truncation by the reader
    Dl_info info;
    const char *name = (dladdr(header, &info) != 0 && info.dli_fname) ? info.dli_fname : "";
    sheepit_internal_strlcpy(s_entries[i].name, name, sizeof(s_entries[i].name));
    s_entries[i].header = header;
    atomic_store_explicit(&s_ready[i], 1, memory_order_release);
}

static void on_remove_image(const struct mach_header *header, intptr_t slide) {
    (void)slide;
    uint32_t n = atomic_load_explicit(&s_reserved, memory_order_acquire);
    if (n > SHEEPIT_SNAPSHOT_CAPACITY) n = SHEEPIT_SNAPSHOT_CAPACITY;
    for (uint32_t i = 0; i < n; i++) {
        if (s_entries[i].header == header) atomic_store_explicit(&s_ready[i], 0, memory_order_release);
    }
}

static void register_callbacks(void) {
    // Invokes on_add_image for every image already loaded, then for each later one.
    _dyld_register_func_for_add_image(on_add_image);
    _dyld_register_func_for_remove_image(on_remove_image);
}

void sheepit_image_snapshot_prepare(void) {
    pthread_once(&s_once, register_callbacks);
}

bool sheepit_internal_snapshot_overflowed(void) {
    return atomic_load_explicit(&s_reserved, memory_order_acquire) > SHEEPIT_SNAPSHOT_CAPACITY;
}

uint32_t sheepit_internal_snapshot_extent(void) {
    uint32_t n = atomic_load_explicit(&s_reserved, memory_order_acquire);
    return n < SHEEPIT_SNAPSHOT_CAPACITY ? n : SHEEPIT_SNAPSHOT_CAPACITY;
}

bool sheepit_internal_snapshot_get(uint32_t index, const char **name, const struct mach_header **header) {
    if (index >= SHEEPIT_SNAPSHOT_CAPACITY) return false;
    if (!atomic_load_explicit(&s_ready[index], memory_order_acquire)) return false;
    *name = s_entries[index].name;
    *header = s_entries[index].header;
    return true;
}

uint32_t sheepit_image_snapshot_count(void) {
    uint32_t n = sheepit_internal_snapshot_extent();
    uint32_t ready = 0;
    for (uint32_t i = 0; i < n; i++) {
        if (atomic_load_explicit(&s_ready[i], memory_order_acquire)) ready++;
    }
    return ready;
}

bool sheepit_image_snapshot_contains_path(const char *path) {
    const char *name = NULL;
    const struct mach_header *header = NULL;
    uint32_t n = sheepit_internal_snapshot_extent();
    for (uint32_t i = 0; i < n; i++) {
        if (sheepit_internal_snapshot_get(i, &name, &header) && strcmp(name, path) == 0) return true;
    }
    return false;
}

#else

void sheepit_image_snapshot_prepare(void) {}
uint32_t sheepit_image_snapshot_count(void) { return 0; }
bool sheepit_image_snapshot_contains_path(const char *path) { (void)path; return false; }

#endif
