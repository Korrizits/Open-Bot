#pragma once
#include <stdint.h>
#include <stdlib.h>

// The caller owns the returned UTF-8 JSON. No pointer into Swift is retained.
extern char *OpenBotProxyCall(const void *bytes, int32_t count);
