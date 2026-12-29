#pragma once
#include <cstddef>
#include <sys/types.h>
/** Maps the model at this file range for the life of the process. The caller keeps the descriptor. */
bool attach_grammar(int fd, off64_t offset, size_t length);
