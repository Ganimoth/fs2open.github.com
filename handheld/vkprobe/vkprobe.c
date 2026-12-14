/*
 * vkprobe: checks that Vulkan really works here, the way the game will use it, before the launch
 * script picks it. A Vulkan driver file on the system doesn't mean the driver runs: a firmware may ship
 * a vendor driver that doesn't support its kernel.
 *
 *   vkprobe [--display]
 *
 * Succeeds (exit 0) when the Vulkan loader (libvulkan.so.1, found like the game finds it) yields a GPU
 * (not a CPU renderer such as llvmpipe) with Vulkan 1.1 and a graphics queue, a device can be created
 * on it, and, with --display, it has a display to present to through VK_KHR_display (what the SDL
 * shim uses without a compositor). Prints one line saying what it found or why it failed.
 */
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static PFN_vkGetInstanceProcAddr gipa;

#define INSTANCE_FN(instance, name) PFN_##name name = (PFN_##name)gipa(instance, #name)

static int fail(const char *what)
{
	printf("vkprobe: %s\n", what);
	return 1;
}

static int has_extension(const VkExtensionProperties *exts, uint32_t count, const char *name)
{
	for (uint32_t i = 0; i < count; i++) {
		if (strcmp(exts[i].extensionName, name) == 0) {
			return 1;
		}
	}
	return 0;
}

int main(int argc, char **argv)
{
	const int need_display = argc > 1 && strcmp(argv[1], "--display") == 0;

	void *loader = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
	if (!loader) {
		printf("vkprobe: no Vulkan loader: %s\n", dlerror());
		return 1;
	}
	gipa = (PFN_vkGetInstanceProcAddr)dlsym(loader, "vkGetInstanceProcAddr");
	if (!gipa) {
		return fail("the Vulkan loader has no vkGetInstanceProcAddr");
	}

	INSTANCE_FN(VK_NULL_HANDLE, vkEnumerateInstanceExtensionProperties);
	INSTANCE_FN(VK_NULL_HANDLE, vkCreateInstance);
	uint32_t ext_count = 0;
	if (vkEnumerateInstanceExtensionProperties(NULL, &ext_count, NULL) != VK_SUCCESS) {
		return fail("no Vulkan driver could be loaded");
	}
	VkExtensionProperties *exts = calloc(ext_count ? ext_count : 1, sizeof(*exts));
	vkEnumerateInstanceExtensionProperties(NULL, &ext_count, exts);

	const int have_display = has_extension(exts, ext_count, VK_KHR_SURFACE_EXTENSION_NAME) &&
	                         has_extension(exts, ext_count, VK_KHR_DISPLAY_EXTENSION_NAME);
	free(exts);
	if (need_display && !have_display) {
		return fail("no driver offers VK_KHR_display");
	}

	const char *instance_exts[] = {VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_DISPLAY_EXTENSION_NAME};
	VkApplicationInfo app = {
		.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
		.pApplicationName = "vkprobe",
		.apiVersion = VK_API_VERSION_1_1,
	};
	VkInstanceCreateInfo instance_info = {
		.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
		.pApplicationInfo = &app,
		.enabledExtensionCount = have_display ? 2 : 0,
		.ppEnabledExtensionNames = instance_exts,
	};
	VkInstance instance;
	VkResult result = vkCreateInstance(&instance_info, NULL, &instance);
	if (result != VK_SUCCESS) {
		printf("vkprobe: vkCreateInstance failed (%d)\n", result);
		return 1;
	}

	INSTANCE_FN(instance, vkEnumeratePhysicalDevices);
	INSTANCE_FN(instance, vkGetPhysicalDeviceProperties);
	INSTANCE_FN(instance, vkGetPhysicalDeviceQueueFamilyProperties);
	INSTANCE_FN(instance, vkCreateDevice);
	INSTANCE_FN(instance, vkDestroyInstance);
	PFN_vkGetPhysicalDeviceDisplayPropertiesKHR vkGetPhysicalDeviceDisplayPropertiesKHR =
		have_display ? (PFN_vkGetPhysicalDeviceDisplayPropertiesKHR)gipa(instance, "vkGetPhysicalDeviceDisplayPropertiesKHR")
		             : NULL;

	uint32_t device_count = 0;
	vkEnumeratePhysicalDevices(instance, &device_count, NULL);
	VkPhysicalDevice *devices = calloc(device_count ? device_count : 1, sizeof(*devices));
	vkEnumeratePhysicalDevices(instance, &device_count, devices);

	const char *reason = "no GPU found (only CPU renderers, or none)";
	char found[300] = "";
	for (uint32_t d = 0; d < device_count && !found[0]; d++) {
		VkPhysicalDeviceProperties props;
		vkGetPhysicalDeviceProperties(devices[d], &props);
		if (props.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU) {
			continue;
		}
		if (props.apiVersion < VK_API_VERSION_1_1) {
			reason = "the GPU's driver offers less than Vulkan 1.1";
			continue;
		}

		uint32_t family_count = 0;
		vkGetPhysicalDeviceQueueFamilyProperties(devices[d], &family_count, NULL);
		VkQueueFamilyProperties *families = calloc(family_count ? family_count : 1, sizeof(*families));
		vkGetPhysicalDeviceQueueFamilyProperties(devices[d], &family_count, families);
		uint32_t family = UINT32_MAX;
		for (uint32_t f = 0; f < family_count; f++) {
			if (families[f].queueFlags & VK_QUEUE_GRAPHICS_BIT) {
				family = f;
				break;
			}
		}
		free(families);
		if (family == UINT32_MAX) {
			reason = "the GPU has no graphics queue";
			continue;
		}

		if (need_display) {
			uint32_t display_count = 0;
			if (!vkGetPhysicalDeviceDisplayPropertiesKHR ||
			    vkGetPhysicalDeviceDisplayPropertiesKHR(devices[d], &display_count, NULL) != VK_SUCCESS ||
			    display_count == 0) {
				reason = "the GPU has no display to present to";
				continue;
			}
		}

		const float priority = 1.0f;
		VkDeviceQueueCreateInfo queue_info = {
			.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
			.queueFamilyIndex = family,
			.queueCount = 1,
			.pQueuePriorities = &priority,
		};
		VkDeviceCreateInfo device_info = {
			.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
			.queueCreateInfoCount = 1,
			.pQueueCreateInfos = &queue_info,
		};
		VkDevice device;
		result = vkCreateDevice(devices[d], &device_info, NULL, &device);
		if (result != VK_SUCCESS) {
			reason = "creating a device on the GPU failed";
			continue;
		}
		PFN_vkDestroyDevice vkDestroyDevice = (PFN_vkDestroyDevice)gipa(instance, "vkDestroyDevice");
		vkDestroyDevice(device, NULL);

		snprintf(found, sizeof(found), "%s, Vulkan %u.%u", props.deviceName, VK_API_VERSION_MAJOR(props.apiVersion),
		         VK_API_VERSION_MINOR(props.apiVersion));
	}
	free(devices);
	vkDestroyInstance(instance, NULL);

	if (!found[0]) {
		return fail(reason);
	}
	printf("vkprobe: OK, %s\n", found);
	return 0;
}
