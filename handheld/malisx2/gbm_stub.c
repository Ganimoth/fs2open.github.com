/*
 * A stand-in libgbm.so.1, so that the malisx2 Vulkan driver (which links libgbm.so.1) loads on systems
 * without that file:
 *
 *  - framebuffer-only firmwares (knulli on the Allwinner H700) have no GBM at all. malisx2 only calls
 *    GBM for scanout buffers on a DRM display, which they lack, so it never gets here;
 *  - firmwares whose GBM lives under another name, typically inside Arm's Mali blob (libmali.so, as
 *    on AmberELEC) or only as a libgbm.so link. There malisx2 does call GBM, and every call goes to
 *    that library.
 *
 * The real GBM is, in this order: FS2_GBM_LIB if set, a GBM already loaded in the process, libgbm.so,
 * then the Mali blob's names. Without one, every call fails cleanly.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct gbm_device;
struct gbm_bo;

#define EXPORT __attribute__((visibility("default")))

static void *real_gbm = NULL;
static pthread_once_t real_gbm_once = PTHREAD_ONCE_INIT;

/* Whether sym is defined by this stand-in rather than by a real GBM */
static int is_ours(void *sym)
{
	Dl_info sym_info, our_info;
	if (!dladdr(sym, &sym_info) || !dladdr((void *)&is_ours, &our_info)) {
		return 0;
	}
	return sym_info.dli_fbase == our_info.dli_fbase;
}

static int try_library(const char *name)
{
	void *handle = dlopen(name, RTLD_NOW | RTLD_LOCAL);
	if (!handle) {
		return 0;
	}
	void *sym = dlsym(handle, "gbm_create_device");
	if (!sym || is_ours(sym)) {
		dlclose(handle);
		return 0;
	}
	real_gbm = handle;
	fprintf(stderr, "libgbm stand-in: using GBM from %s\n", name);
	return 1;
}

static void find_real_gbm(void)
{
	const char *forced = getenv("FS2_GBM_LIB");
	if (forced && *forced && try_library(forced)) {
		return;
	}

	/* A GBM the process already has in its global scope (e.g. loaded by the system's SDL2) */
	void *sym = dlsym(RTLD_NEXT, "gbm_create_device");
	if (sym && !is_ours(sym)) {
		real_gbm = RTLD_NEXT;
		fprintf(stderr, "libgbm stand-in: using the GBM already loaded in the process\n");
		return;
	}

	static const char *const candidates[] = {
		"libgbm.so", "libmali.so.1", "libmali.so", "libMali.so", "libmali-bifrost-g31-rxp0-gbm.so",
	};
	for (size_t i = 0; i < sizeof(candidates) / sizeof(candidates[0]); i++) {
		if (try_library(candidates[i])) {
			return;
		}
	}
	fprintf(stderr, "libgbm stand-in: no GBM on this system, GBM calls fail\n");
}

static void *real(const char *name)
{
	pthread_once(&real_gbm_once, find_real_gbm);
	if (!real_gbm) {
		return NULL;
	}
	void *sym = dlsym(real_gbm, name);
	return (sym && !is_ours(sym)) ? sym : NULL;
}

EXPORT struct gbm_device *gbm_create_device(int fd)
{
	struct gbm_device *(*fn)(int) = (struct gbm_device * (*)(int)) real("gbm_create_device");
	if (!fn) {
		errno = ENOSYS;
		return NULL;
	}
	return fn(fd);
}

EXPORT void gbm_device_destroy(struct gbm_device *gbm)
{
	void (*fn)(struct gbm_device *) = (void (*)(struct gbm_device *))real("gbm_device_destroy");
	if (fn) {
		fn(gbm);
	}
}

EXPORT struct gbm_bo *gbm_bo_create(struct gbm_device *gbm, uint32_t width, uint32_t height, uint32_t format,
                                    uint32_t flags)
{
	struct gbm_bo *(*fn)(struct gbm_device *, uint32_t, uint32_t, uint32_t, uint32_t) =
		(struct gbm_bo * (*)(struct gbm_device *, uint32_t, uint32_t, uint32_t, uint32_t)) real("gbm_bo_create");
	if (!fn) {
		errno = ENOSYS;
		return NULL;
	}
	return fn(gbm, width, height, format, flags);
}

EXPORT void gbm_bo_destroy(struct gbm_bo *bo)
{
	void (*fn)(struct gbm_bo *) = (void (*)(struct gbm_bo *))real("gbm_bo_destroy");
	if (fn) {
		fn(bo);
	}
}

EXPORT int gbm_bo_get_fd(struct gbm_bo *bo)
{
	int (*fn)(struct gbm_bo *) = (int (*)(struct gbm_bo *))real("gbm_bo_get_fd");
	if (!fn) {
		errno = ENOSYS;
		return -1;
	}
	return fn(bo);
}

EXPORT uint32_t gbm_bo_get_stride(struct gbm_bo *bo)
{
	uint32_t (*fn)(struct gbm_bo *) = (uint32_t (*)(struct gbm_bo *))real("gbm_bo_get_stride");
	return fn ? fn(bo) : 0;
}
