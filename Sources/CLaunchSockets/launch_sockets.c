#include "CLaunchSockets.h"
#include <launch.h>
#include <stdlib.h>

int moorings_launchd_sockets(const char *name, int *out, size_t capacity) {
  int *sockets = NULL;
  size_t count = 0;
  int error = launch_activate_socket(name, &sockets, &count);
  if (error != 0) return -error;
  if (count > capacity) count = capacity;
  for (size_t i = 0; i < count; i++) out[i] = sockets[i];
  free(sockets);
  return (int)count;
}
