package main

import (
	"encoding/json"
	"log"
	"os"
	"strings"
	"sync"
	"time"
)

const suffix = ".localhost"

// registry is the list of tools as it is on disk right now. Looking whether the file changed
// takes a few microseconds, so it is done for every request, and a change counts at once,
// whoever made it.
type registry struct {
	path string

	mu    sync.Mutex
	read  time.Time
	size  int64
	ports map[string]int
}

// port answers where a host leads, or 0 when it isn't a registered name.
func (r *registry) port(host string) int {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.refresh()
	return r.ports[strings.ToLower(host)]
}

func (r *registry) has(host string) bool { return r.port(host) != 0 }

func (r *registry) refresh() {
	info, err := os.Stat(r.path)
	if err != nil {
		if !os.IsNotExist(err) {
			log.Print(err)
		}
		r.ports, r.read, r.size = nil, time.Time{}, 0
		return
	}
	if info.ModTime().Equal(r.read) && info.Size() == r.size {
		return
	}
	// Noted before it is known to be good: a broken file is reported once, not per request.
	r.read, r.size = info.ModTime(), info.Size()
	var list struct {
		Tools []struct {
			Name string `json:"name"`
			Port int    `json:"port"`
		} `json:"tools"`
	}
	data, err := os.ReadFile(r.path)
	if err == nil {
		err = json.Unmarshal(data, &list)
	}
	if err != nil {
		log.Printf("the list of tools can't be read, so the last one stays: %v", err)
		return
	}
	ports := make(map[string]int, len(list.Tools))
	for _, tool := range list.Tools {
		if tool.Name != "" && tool.Port > 0 && tool.Port < 65536 {
			ports[strings.ToLower(tool.Name)+suffix] = tool.Port
		}
	}
	r.ports = ports
}
