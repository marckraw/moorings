package main

/*
#include <launch.h>
#include <stdlib.h>
*/
import "C"

import (
	"fmt"
	"net"
	"os"
	"syscall"
	"unsafe"
)

// launchdListeners takes the sockets launchd opened for this program. An ordinary program can't
// open them itself: macOS lets it have ports 80 and 443 on every network at once or not at all,
// and launchd can open them on this Mac's own addresses only.
func launchdListeners(name string) ([]net.Listener, error) {
	named := C.CString(name)
	defer C.free(unsafe.Pointer(named))
	var given *C.int
	var count C.size_t
	if code := C.launch_activate_socket(named, &given, &count); code != 0 {
		return nil, fmt.Errorf(
			"launchd gave no %q sockets (%v). Moorings starts the router: moorings install",
			name, syscall.Errno(code))
	}
	defer C.free(unsafe.Pointer(given))
	var listeners []net.Listener
	for _, socket := range unsafe.Slice(given, count) {
		file := os.NewFile(uintptr(socket), name)
		listener, err := net.FileListener(file) // a copy, so the original can be closed
		file.Close()
		if err != nil {
			return nil, err
		}
		// The agent's description says so already. This makes sure, whoever wrote it.
		if address, ok := listener.Addr().(*net.TCPAddr); !ok || !address.IP.IsLoopback() {
			return nil, fmt.Errorf("%v is open to the network; the router only serves this Mac", listener.Addr())
		}
		listeners = append(listeners, listener)
	}
	if len(listeners) == 0 {
		return nil, fmt.Errorf("launchd opened no %q sockets", name)
	}
	return listeners, nil
}
