package main

import (
	"bufio"
	"crypto/tls"
	"crypto/x509"
	"encoding/pem"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func portOf(t *testing.T, address string) int {
	t.Helper()
	_, port, err := net.SplitHostPort(strings.TrimPrefix(address, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	var number int
	fmt.Sscan(port, &number)
	return number
}

func write(t *testing.T, folder, list string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(folder, "tools.json"), []byte(list), 0o600); err != nil {
		t.Fatal(err)
	}
}

// harbour is the router as launchd starts it, on ports of its own, and a browser that trusts it.
type harbour struct {
	folder  string
	address string
	plain   string
	browser *http.Client
	trusted *x509.CertPool
}

func start(t *testing.T, list string) *harbour {
	t.Helper()
	h := &harbour{folder: t.TempDir(), trusted: x509.NewCertPool()}
	if err := makeAuthority(h.folder, time.Now()); err != nil {
		t.Fatal(err)
	}
	write(t, h.folder, list)
	root, err := os.ReadFile(filepath.Join(h.folder, rootFile))
	if err != nil {
		t.Fatal(err)
	}
	h.trusted.AppendCertsFromPEM(root)
	tools := &registry{path: filepath.Join(h.folder, "tools.json")}
	certificates := &issuer{folder: h.folder, knows: tools.has}
	secure := httptest.NewUnstartedServer(newProxy(tools))
	secure.EnableHTTP2 = true
	secure.TLS = certificates.config()
	// httptest brings a certificate of its own, and prefers it when a client names no host.
	secure.StartTLS()
	secure.TLS.Certificates = nil
	plain := httptest.NewServer(redirect(tools))
	t.Cleanup(func() { secure.CloseClientConnections(); secure.Close(); plain.Close() })
	h.address, h.plain = secure.Listener.Addr().String(), plain.Listener.Addr().String()
	h.browser = &http.Client{
		Transport: &http.Transport{
			ForceAttemptHTTP2: true,
			TLSClientConfig:   &tls.Config{RootCAs: h.trusted},
			Dial:              func(network, _ string) (net.Conn, error) { return net.Dial("tcp", h.address) },
		},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	return h
}

func (h *harbour) get(t *testing.T, address string) (int, string, *http.Response) {
	t.Helper()
	answer, err := h.browser.Get(address)
	if err != nil {
		t.Fatal(err)
	}
	defer answer.Body.Close()
	body, _ := io.ReadAll(answer.Body)
	return answer.StatusCode, string(body), answer
}

func TestANameLeadsToItsTool(t *testing.T) {
	tool := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, r.Host, " ", r.URL.RequestURI(), " ", r.Header.Get("X-Forwarded-Proto"), " ", r.Header.Get("X-Forwarded-Host"))
	}))
	defer tool.Close()
	h := start(t, fmt.Sprintf(`{"tools":[{"name":"web","port":%d,"start":{"agent":"x"}}]}`, portOf(t, tool.URL)))
	status, body, answer := h.get(t, "https://web.localhost/a%2Fb//c?d=1;2")
	if want := "web.localhost /a%2Fb//c?d=1;2 https web.localhost"; status != 200 || body != want {
		t.Fatalf("got %d %q, want %q", status, body, want)
	}
	if answer.ProtoMajor != 2 {
		t.Errorf("answered over %s", answer.Proto)
	}
}

func TestOnlyRegisteredNamesGoAnywhere(t *testing.T) {
	h := start(t, `{"tools":[{"name":"web","port":1}]}`)
	if status, body, _ := h.get(t, "https://other.localhost/"); status != 404 || !strings.Contains(body, "No tool") {
		t.Errorf("unknown name: %d %q", status, body)
	}
	if status, body, _ := h.get(t, "https://web.localhost/"); status != 502 || !strings.Contains(body, "Is it running?") {
		t.Errorf("stopped tool: %d %q", status, body)
	}
	// The name in the certificate and the name asked for can differ: the second one counts.
	request, _ := http.NewRequest("GET", "https://web.localhost/", nil)
	request.Host = "evil.example"
	answer, err := h.browser.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	answer.Body.Close()
	if answer.StatusCode != 404 {
		t.Errorf("a stranger's name got %d", answer.StatusCode)
	}
	if _, err := h.browser.Get("https://evil.example/"); err == nil {
		t.Error("a stranger's name got a certificate")
	}
}

func TestPlainRequestsAreSentToHTTPS(t *testing.T) {
	h := start(t, `{"tools":[{"name":"web","port":1}]}`)
	for host, want := range map[string]string{
		"web.localhost": "https://web.localhost/a//b?c=d", "WEB.localhost:80": "https://web.localhost/a//b?c=d", "evil.example": "",
	} {
		request, _ := http.NewRequest("GET", "http://"+h.plain+"/a//b?c=d", nil)
		request.Host = host
		client := &http.Client{CheckRedirect: h.browser.CheckRedirect}
		answer, err := client.Do(request)
		if err != nil {
			t.Fatal(err)
		}
		answer.Body.Close()
		if got := answer.Header.Get("Location"); got != want {
			t.Errorf("%s leads to %q, want %q (%d)", host, got, want, answer.StatusCode)
		}
	}
}

func TestAChangeOfTheListCountsAtOnce(t *testing.T) {
	tool := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { fmt.Fprint(w, "hi") }))
	defer tool.Close()
	h := start(t, `{"tools":[]}`)
	if status, _, _ := h.get(t, "https://web.localhost/"); status != 404 {
		t.Fatalf("before: %d", status)
	}
	write(t, h.folder, fmt.Sprintf(`{"tools":[{"name":"web","port":%d}]}`, portOf(t, tool.URL)))
	if status, body, _ := h.get(t, "https://web.localhost/"); status != 200 || body != "hi" {
		t.Fatalf("added: %d %q", status, body)
	}
	write(t, h.folder, `{"tools":[{"na`)
	if status, _, _ := h.get(t, "https://web.localhost/"); status != 200 {
		t.Fatalf("a list that is broken for a moment: %d", status)
	}
	write(t, h.folder, `{"tools":[]}`)
	if status, _, _ := h.get(t, "https://web.localhost/"); status != 404 {
		t.Fatalf("removed: %d", status)
	}
}

func TestAnAnswerArrivesPieceByPiece(t *testing.T) {
	next := make(chan bool)
	tool := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		for range 3 {
			fmt.Fprint(w, "data: piece\n\n")
			w.(http.Flusher).Flush()
			<-next // the next piece only comes once this one has arrived
		}
	}))
	defer tool.Close()
	h := start(t, fmt.Sprintf(`{"tools":[{"name":"web","port":%d}]}`, portOf(t, tool.URL)))
	answer, err := h.browser.Get("https://web.localhost/")
	if err != nil {
		t.Fatal(err)
	}
	defer answer.Body.Close()
	lines := bufio.NewReader(answer.Body)
	for range 3 {
		if line, err := lines.ReadString('\n'); err != nil || line != "data: piece\n" {
			t.Fatalf("%q %v", line, err)
		}
		lines.ReadString('\n')
		next <- true
	}
}

// What a WebSocket does: after the upgrade, both sides talk whenever they like.
func TestAConnectionCanBeUpgraded(t *testing.T) {
	tool := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Upgrade") != "websocket" || r.Header.Get("Origin") != "https://web.localhost" {
			t.Errorf("the tool got %v", r.Header)
		}
		connection, both, _ := w.(http.Hijacker).Hijack()
		defer connection.Close()
		both.WriteString("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\nfirst\n")
		both.Flush()
		for {
			line, err := both.ReadString('\n')
			if err != nil {
				return
			}
			both.WriteString("back: " + line)
			both.Flush()
		}
	}))
	defer tool.Close()
	h := start(t, fmt.Sprintf(`{"tools":[{"name":"web","port":%d}]}`, portOf(t, tool.URL)))
	connection, err := tls.Dial("tcp", h.address, &tls.Config{RootCAs: h.trusted, ServerName: "web.localhost", NextProtos: []string{"http/1.1"}})
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	connection.SetDeadline(time.Now().Add(5 * time.Second))
	fmt.Fprint(connection, "GET /socket HTTP/1.1\r\nHost: web.localhost\r\nOrigin: https://web.localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
	reader := bufio.NewReader(connection)
	answer, err := http.ReadResponse(reader, nil)
	if err != nil || answer.StatusCode != 101 {
		t.Fatalf("%v %v", answer, err)
	}
	for _, want := range []string{"first\n", "back: one\n", "back: two\n"} {
		if line, err := reader.ReadString('\n'); line != want {
			t.Fatalf("got %q %v, want %q", line, err, want)
		}
		if want != "back: two\n" {
			fmt.Fprintln(connection, map[string]string{"first\n": "one", "back: one\n": "two"}[want])
		}
	}
}

func TestALargeUploadComesThroughWhole(t *testing.T) {
	const size = 64 << 20
	tool := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		count, _ := io.Copy(io.Discard, r.Body)
		fmt.Fprint(w, count)
	}))
	defer tool.Close()
	h := start(t, fmt.Sprintf(`{"tools":[{"name":"web","port":%d}]}`, portOf(t, tool.URL)))
	answer, err := h.browser.Post("https://web.localhost/", "application/octet-stream", io.LimitReader(zeros{}, size))
	if err != nil {
		t.Fatal(err)
	}
	defer answer.Body.Close()
	if body, _ := io.ReadAll(answer.Body); string(body) != fmt.Sprint(size) {
		t.Fatalf("the tool got %s of %d", body, size)
	}
}

type zeros struct{}

func (zeros) Read(p []byte) (int, error) { clear(p); return len(p), nil }

func TestTheAuthorityCanOnlySignForThisMac(t *testing.T) {
	folder := t.TempDir()
	now := time.Now()
	if err := makeAuthority(folder, now); err != nil {
		t.Fatal(err)
	}
	names, err := os.ReadDir(folder)
	if err != nil || len(names) != 3 {
		t.Fatalf("%v %v", names, err)
	}
	if info, _ := os.Stat(filepath.Join(folder, keyFile)); info.Mode().Perm() != 0o600 {
		t.Errorf("others can read the key: %v", info.Mode())
	}
	before, _ := os.ReadFile(filepath.Join(folder, rootFile))
	if err := makeAuthority(folder, now); err != nil {
		t.Fatal(err)
	}
	if after, _ := os.ReadFile(filepath.Join(folder, rootFile)); string(after) != string(before) {
		t.Error("a second time made another authority, which the Mac doesn't trust")
	}

	roots := x509.NewCertPool()
	roots.AppendCertsFromPEM(before)
	i := &issuer{folder: folder, knows: func(string) bool { return true }}
	verify := func(host string) error {
		made, err := i.issue(host, now)
		if err != nil {
			t.Fatal(err)
		}
		between := x509.NewCertPool()
		issuer, _ := x509.ParseCertificate(made.Certificate[1])
		between.AddCert(issuer)
		_, err = made.Leaf.Verify(x509.VerifyOptions{DNSName: host, Roots: roots, Intermediates: between, CurrentTime: now})
		return err
	}
	if err := verify("web.localhost"); err != nil {
		t.Error(err)
	}
	for _, host := range []string{"example.com", "localhost.example.com", "notlocalhost"} {
		if verify(host) == nil {
			t.Errorf("%s was accepted", host)
		}
	}
}

func TestACertificateIsKeptAndMadeAgainInTime(t *testing.T) {
	folder := t.TempDir()
	now := time.Now()
	if err := makeAuthority(folder, now); err != nil {
		t.Fatal(err)
	}
	i := &issuer{folder: folder, knows: func(host string) bool { return host == "web.localhost" }}
	get := func(host string, at time.Time) *tls.Certificate {
		made, err := i.certificate(host, at)
		if err != nil {
			t.Fatal(err)
		}
		return made
	}
	first := get("web.localhost", now)
	if get("WEB.localhost", now.Add(20*24*time.Hour)) != first {
		t.Error("made again too early")
	}
	if later := get("web.localhost", now.Add(24*24*time.Hour)); later == first || !later.Leaf.NotAfter.After(first.Leaf.NotAfter) {
		t.Error("not made again in time")
	}
	get("typo.localhost", now)
	if len(i.made) != 1 {
		t.Errorf("%d certificates are kept", len(i.made))
	}
}

// Writes certificates for macOS itself to judge, with `security verify-cert`.
func TestWriteForMacOS(t *testing.T) {
	folder := os.Getenv("MOORINGS_CERTIFICATES")
	if folder == "" {
		t.Skip("MOORINGS_CERTIFICATES isn't set")
	}
	if err := makeAuthority(folder, time.Now()); err != nil {
		t.Fatal(err)
	}
	i := &issuer{folder: folder, knows: func(string) bool { return true }}
	for _, host := range []string{"web.localhost", "example.com"} {
		made, err := i.issue(host, time.Now())
		if err != nil {
			t.Fatal(err)
		}
		data := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: made.Certificate[0]})
		if err := os.WriteFile(filepath.Join(folder, host+".pem"), data, 0o600); err != nil {
			t.Fatal(err)
		}
	}
}
