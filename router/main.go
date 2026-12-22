// The router: listens on this Mac's ports 80 and 443 and sends each name to its tool's port.
//
//	moorings-router <folder>            started by launchd, which hands over the listening sockets
//	moorings-router authority <folder>  makes this Mac's own certificate authority, once
//
// The folder holds the list of tools and the authority. Both are read again when they change, so
// the router never has to be told anything.
package main

import (
	"log"
	"net/http"
	"os"
	"path/filepath"
	"time"
)

func main() {
	log.SetFlags(log.LstdFlags)
	var err error
	switch {
	case len(os.Args) == 3 && os.Args[1] == "authority":
		err = makeAuthority(os.Args[2], time.Now())
	case len(os.Args) == 2:
		err = serve(os.Args[1])
	default:
		log.Fatal("usage: moorings-router <folder> | moorings-router authority <folder>")
	}
	if err != nil {
		log.Fatal(err)
	}
}

func serve(folder string) error {
	tools := &registry{path: filepath.Join(folder, "tools.json")}
	certificates := &issuer{folder: folder, knows: tools.has}
	plain, err := launchdListeners("http")
	if err != nil {
		return err
	}
	secure, err := launchdListeners("https")
	if err != nil {
		return err
	}

	toHTTPS := &http.Server{Handler: redirect(tools), ReadHeaderTimeout: 10 * time.Second}
	proxy := &http.Server{
		Handler:           newProxy(tools),
		TLSConfig:         certificates.config(),
		ReadHeaderTimeout: 10 * time.Second,
	}
	failed := make(chan error)
	for _, listener := range plain {
		go func() { failed <- toHTTPS.Serve(listener) }()
	}
	for _, listener := range secure {
		go func() { failed <- proxy.ServeTLS(listener, "", "") }()
	}
	return <-failed
}
