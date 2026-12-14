#pragma once

// Used by imgui_impl_opengl3.cpp on Linux GLES builds: the GLES3 entry points come from glad_gles,
// which the engine loads through SDL_GL_GetProcAddress, so the binary does not link libGLESv2 directly.
#include <glad/glad.h>
