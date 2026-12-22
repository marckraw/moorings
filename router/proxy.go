package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// hostOf is the name a request was made to, without a port.
func hostOf(r *http.Request) string {
	host := r.Host
	if name, _, err := net.SplitHostPort(host); err == nil {
		host = name
	}
	return strings.ToLower(host)
}

func say(w http.ResponseWriter, status int, words string) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	fmt.Fprintln(w, words)
}

// Only registered names go anywhere. A stranger's page that points its own name at this Mac gets
// this, not a tool.
func unknown(w http.ResponseWriter) {
	say(w, http.StatusNotFound, "No tool is registered under this name.")
}

func redirect(tools *registry) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host := hostOf(r)
		if !tools.has(host) {
			unknown(w)
			return
		}
		// Not http.Redirect: that one tidies the path, and a tool gets what was asked for.
		w.Header().Set("Location", "https://"+host+r.URL.RequestURI())
		w.WriteHeader(http.StatusTemporaryRedirect)
	})
}

func newProxy(tools *registry) http.Handler {
	dialer := &net.Dialer{Timeout: 5 * time.Second}
	proxy := &httputil.ReverseProxy{
		Rewrite: func(r *httputil.ProxyRequest) {
			// "localhost", not an address: some servers listen on IPv4 only and others on IPv6
			// only. The tool still sees the name that was asked for.
			port := r.In.Context().Value(portKey{}).(int)
			r.SetURL(&url.URL{Scheme: "http", Host: net.JoinHostPort("localhost", strconv.Itoa(port))})
			r.Out.Host = r.In.Host
			// As it was asked for: Go leaves out the parts of a query it can't make sense of.
			r.Out.URL.RawQuery = r.In.URL.RawQuery
			r.SetXForwarded()
		},
		Transport: &http.Transport{
			Proxy:               nil, // never through a proxy set for the rest of the Mac
			DialContext:         dialer.DialContext,
			DisableCompression:  true, // what the tool sends is passed on as it is
			MaxIdleConnsPerHost: 32,
			IdleConnTimeout:     30 * time.Second,
		},
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			var refused *net.OpError
			switch {
			case errors.Is(err, context.Canceled): // whoever asked has left
			case errors.As(err, &refused) && refused.Op == "dial":
				say(w, http.StatusBadGateway,
					hostOf(r)+" is registered, but nothing answers on its port. Is it running?")
			default:
				log.Printf("%s: %v", hostOf(r), err)
				say(w, http.StatusBadGateway, hostOf(r)+" broke off before it answered.")
			}
		},
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		port := tools.port(hostOf(r))
		if port == 0 {
			unknown(w)
			return
		}
		proxy.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), portKey{}, port)))
	})
}

type portKey struct{}
