package main

import (
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"errors"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	rootFile   = "authority.pem"     // what this Mac is asked to trust
	issuerFile = "issuer.pem"        // signed by it, and what signs the tools' certificates
	keyFile    = "issuer-key.pem"    // the issuer's key; the root's is never written down
	lifetime   = 30 * 24 * time.Hour // of a tool's certificate, which only lives in memory
	renewal    = 7 * 24 * time.Hour  // before it ends
)

func serial() *big.Int {
	number, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 127))
	if err != nil {
		panic(err)
	}
	return number
}

// makeAuthority makes two certificates. The Mac trusts the first, whose key is forgotten as soon
// as it has signed the second. The second can sign for names under .localhost and for nothing
// else, and every browser checks that. So whoever steals its key still can't pose as a website.
func makeAuthority(folder string, now time.Time) error {
	if _, err := os.Stat(filepath.Join(folder, keyFile)); err == nil {
		return nil
	}
	rootKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return err
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return err
	}
	authority := func(name string) *x509.Certificate {
		return &x509.Certificate{
			SerialNumber:                serial(),
			Subject:                     pkix.Name{CommonName: name, Organization: []string{"Moorings"}},
			NotBefore:                   now.Add(-time.Hour),
			NotAfter:                    now.AddDate(10, 0, 0),
			KeyUsage:                    x509.KeyUsageCertSign | x509.KeyUsageCRLSign,
			BasicConstraintsValid:       true,
			IsCA:                        true,
			PermittedDNSDomainsCritical: true,
			PermittedDNSDomains:         []string{"localhost"},
		}
	}
	root := authority("Moorings on this Mac")
	root.MaxPathLen = 1
	rootDER, err := x509.CreateCertificate(rand.Reader, root, root, rootKey.Public(), rootKey)
	if err != nil {
		return err
	}
	issuer := authority("Moorings names")
	issuer.MaxPathLenZero = true
	issuer.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}
	if root, err = x509.ParseCertificate(rootDER); err != nil {
		return err
	}
	issuerDER, err := x509.CreateCertificate(rand.Reader, issuer, root, key.Public(), rootKey)
	if err != nil {
		return err
	}
	keyDER, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(folder, 0o700); err != nil {
		return err
	}
	// The key last: it is what says that the authority is complete.
	for _, file := range []struct {
		name, kind string
		der        []byte
		mode       os.FileMode
	}{
		{rootFile, "CERTIFICATE", rootDER, 0o644},
		{issuerFile, "CERTIFICATE", issuerDER, 0o644},
		{keyFile, "PRIVATE KEY", keyDER, 0o600},
	} {
		data := pem.EncodeToMemory(&pem.Block{Type: file.kind, Bytes: file.der})
		if err := writeFile(filepath.Join(folder, file.name), data, file.mode); err != nil {
			return err
		}
	}
	return nil
}

func writeFile(path string, data []byte, mode os.FileMode) error {
	temporary := path + ".new"
	_ = os.Remove(temporary)
	if err := os.WriteFile(temporary, data, mode); err != nil {
		return err
	}
	return os.Rename(temporary, path)
}

// issuer makes a certificate for each registered name when a browser first asks for it. They are
// kept in memory only.
type issuer struct {
	folder string
	knows  func(host string) bool

	mu     sync.Mutex
	source string    // the authority the certificates below were made with
	since  time.Time // and when its key was written
	made   map[string]*tls.Certificate
}

func (i *issuer) config() *tls.Config {
	return &tls.Config{
		MinVersion: tls.VersionTLS12,
		GetCertificate: func(hello *tls.ClientHelloInfo) (*tls.Certificate, error) {
			return i.certificate(hello.ServerName, time.Now())
		},
	}
}

func (i *issuer) certificate(host string, now time.Time) (*tls.Certificate, error) {
	host = strings.ToLower(host)
	if label, ok := strings.CutSuffix(host, suffix); !ok || label == "" {
		return nil, fmt.Errorf("%q isn't a name under %s", host, suffix)
	}
	if !i.knows(host) {
		// It still gets one, so that a mistyped name shows words and not a warning. But it isn't
		// kept, or a page asking for thousands of names would fill the memory.
		return i.issue(host, now)
	}
	i.mu.Lock()
	defer i.mu.Unlock()
	info, err := os.Stat(filepath.Join(i.folder, keyFile))
	if err != nil {
		return nil, err
	}
	if !info.ModTime().Equal(i.since) {
		i.made, i.since = map[string]*tls.Certificate{}, info.ModTime()
	}
	if known := i.made[host]; known != nil && now.Before(known.Leaf.NotAfter.Add(-renewal)) {
		return known, nil
	}
	made, err := i.issue(host, now)
	if err != nil {
		return nil, err
	}
	i.made[host] = made
	return made, nil
}

func (i *issuer) issue(host string, now time.Time) (*tls.Certificate, error) {
	authority, err := tls.LoadX509KeyPair(
		filepath.Join(i.folder, issuerFile), filepath.Join(i.folder, keyFile))
	if err != nil {
		return nil, err
	}
	signer, ok := authority.PrivateKey.(crypto.Signer)
	if !ok {
		return nil, errors.New("the authority's key can't sign")
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	der, err := x509.CreateCertificate(rand.Reader, &x509.Certificate{
		SerialNumber: serial(),
		Subject:      pkix.Name{CommonName: host, Organization: []string{"Moorings"}},
		DNSNames:     []string{host},
		NotBefore:    now.Add(-time.Hour),
		NotAfter:     now.Add(lifetime),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}, authority.Leaf, key.Public(), signer)
	if err != nil {
		return nil, err
	}
	leaf, err := x509.ParseCertificate(der)
	if err != nil {
		return nil, err
	}
	return &tls.Certificate{
		Certificate: append([][]byte{der}, authority.Certificate...), PrivateKey: key, Leaf: leaf,
	}, nil
}
