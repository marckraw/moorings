#ifndef C_LAUNCH_SOCKETS_H
#define C_LAUNCH_SOCKETS_H

#include <stddef.h>

/// Copies up to `capacity` of the sockets launchd opened under `name` into `out`.
/// Answers how many there are, or minus an errno when launchd has none to give.
int moorings_launchd_sockets(const char *name, int *out, size_t capacity);

#endif
