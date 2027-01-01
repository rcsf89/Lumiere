#pragma once
#include <stddef.h>
#include <stdint.h>

// Both paths must be absolute siblings. Returns the original Win32 error, or zero.
uint32_t lumiere_publish(const uint16_t *destination, const uint16_t *temporary,
                         const void *bytes, size_t count, int replace, const char **stage);
