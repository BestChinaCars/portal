// Portal's experimental gateway and portalctl use disposable TLS identities.
// Keys and the verifier never leave their respective processes.
package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"time"
)

func randomID() string {
	var b [32]byte
	rand.Read(b[:])
	return base64.RawURLEncoding.EncodeToString(b[:])
}
func fingerprint(der []byte) string { return fmt.Sprintf("sha256:%x", sha256.Sum256(der)) }
func identity(role x509.ExtKeyUsage) (tls.Certificate, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return tls.Certificate{}, err
	}
	now := time.Now()
	// The pinned identity lives only in this process. Its certificate must not
	// silently end an otherwise active grant after an hour; revocation and app
	// exit still destroy the private key immediately.
	tpl := &x509.Certificate{SerialNumber: serial, NotBefore: now.Add(-time.Minute), NotAfter: now.AddDate(100, 0, 0), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{role}, IPAddresses: []net.IP{net.IPv4(127, 0, 0, 1)}}
	der, err := x509.CreateCertificate(rand.Reader, tpl, tpl, &key.PublicKey, key)
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, err
}

type client struct {
	http                 *http.Client
	endpoint, pin, token string
	scopes               []string
}

func newClient(endpoint, pin string) (*client, error) {
	cert, err := identity(x509.ExtKeyUsageClientAuth)
	if err != nil {
		return nil, err
	}
	// The exact out-of-band DER hash, not the machine trust store, is the
	// trust anchor. VerifyConnection runs before HTTP bytes can be sent.
	config := &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{cert}, InsecureSkipVerify: true,
		VerifyConnection: func(s tls.ConnectionState) error {
			if len(s.PeerCertificates) != 1 || fingerprint(s.PeerCertificates[0].Raw) != pin {
				return errors.New("unpaired identity")
			}
			leaf := s.PeerCertificates[0]
			roots := x509.NewCertPool()
			roots.AddCert(leaf)
			_, err := leaf.Verify(x509.VerifyOptions{Roots: roots, DNSName: "127.0.0.1", KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}})
			return err
		}}
	transport := &http.Transport{TLSClientConfig: config, DisableCompression: true, MaxResponseHeaderBytes: 8192}
	return &client{endpoint: endpoint, pin: fingerprint(cert.Certificate[0]), http: &http.Client{Transport: transport, Timeout: 12 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}, nil
}
func (c *client) request(method, path string, data any, headers map[string]string) (int, []byte, error) {
	var payload []byte
	if data != nil {
		var err error
		payload, err = json.Marshal(data)
		if err != nil {
			return 0, nil, err
		}
	}
	r, err := http.NewRequest(method, c.endpoint+path, bytes.NewReader(payload))
	if err != nil {
		return 0, nil, err
	}
	for k, v := range headers {
		r.Header.Set(k, v)
	}
	if data != nil {
		r.Header.Set("Content-Type", "application/json")
	}
	if c.token != "" && path != "/v1/sessions" && path != "/v1/pairings" {
		r.Header.Set("Authorization", "Bearer "+c.token)
	}
	res, err := c.http.Do(r)
	if err != nil {
		return 0, nil, errors.New("TLS or transport failure")
	}
	defer res.Body.Close()
	body, err := io.ReadAll(io.LimitReader(res.Body, 256*1024+1))
	if len(body) > 256*1024 {
		return 0, nil, errors.New("oversized response")
	}
	return res.StatusCode, body, err
}
func (c *client) session(id string) (int, error) {
	status, body, err := c.request("POST", "/v1/sessions", map[string]string{"grantId": id}, nil)
	if err == nil && status == 200 {
		var result struct {
			AccessToken string
			Scopes      []string
		}
		if json.Unmarshal(body, &result) != nil || result.AccessToken == "" {
			return 0, errors.New("invalid session")
		}
		c.token = result.AccessToken
		c.scopes = result.Scopes
	}
	return status, err
}
