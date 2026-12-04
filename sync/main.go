// Better Clipboard 0.4 LAN transport. UI commands and events use JSON lines on stdin/stdout.
package main

import (
	"bufio"
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"image/png"
	"io"
	"math/big"
	"net"
	"os"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

const maxImage = 32 << 20
const maxText = 1 << 20
const maxLine = 45 << 20
const inviteLifetime = 3 * time.Minute
const protocol = 1

// Set only in separately linked integration-test builds, never in release builds.
var testBuildName string

type message struct {
	Type    string
	Address string
	Invite  string
	Kind    string
	Data    []byte
	Text    string
	Name    string
}
type invitation struct {
	Version int
	Address string
	Pin     string
	Token   string
}
type link struct {
	mu         sync.Mutex
	output     sync.Mutex
	conn       net.Conn
	listener   *net.TCPListener
	connecting bool
}

func (l *link) emit(m message) {
	l.output.Lock()
	defer l.output.Unlock()
	_ = json.NewEncoder(os.Stdout).Encode(m)
}
func (l *link) fail(err error) { l.emit(message{Type: "error", Text: err.Error()}) }

func read(r *bufio.Reader, limit int, target any) error {
	var line []byte
	for {
		part, more, err := r.ReadLine()
		if err != nil {
			return err
		}
		if len(line)+len(part) > limit {
			return errors.New("message too large")
		}
		line = append(line, part...)
		if !more {
			return json.Unmarshal(line, target)
		}
	}
}
func validIP(ip net.IP) bool {
	return ip != nil && (ip.IsPrivate() || ip.IsLoopback() || ip.IsLinkLocalUnicast())
}
func localAddress(value string) (*net.TCPAddr, error) {
	host, port, err := net.SplitHostPort(value)
	if err != nil || !validIP(net.ParseIP(host)) {
		return nil, errors.New("use a numeric LAN IP address")
	}
	return net.ResolveTCPAddr("tcp", net.JoinHostPort(host, port))
}
func randomToken() (string, error) {
	b := make([]byte, 32)
	_, err := rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b), err
}
func makeCertificate() (tls.Certificate, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return tls.Certificate{}, err
	}
	now := time.Now()
	template := x509.Certificate{SerialNumber: serial, NotBefore: now.Add(-time.Minute), NotAfter: now.Add(24 * time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, err := x509.CreateCertificate(rand.Reader, &template, &template, &key.PublicKey, key)
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, err
}
func fingerprint(der []byte) string { b := sha256.Sum256(der); return hex.EncodeToString(b[:]) }
func validItem(m message) bool {
	switch m.Kind {
	case "text":
		return len(m.Data) > 0 && len(m.Data) <= maxText && utf8.Valid(m.Data)
	case "png":
		if len(m.Data) == 0 || len(m.Data) > maxImage {
			return false
		}
		cfg, err := png.DecodeConfig(bytes.NewReader(m.Data))
		return err == nil && cfg.Width > 0 && cfg.Height > 0 && int64(cfg.Width)*int64(cfg.Height) <= 40_000_000
	}
	return false
}
func (l *link) reserve() bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.conn != nil || l.listener != nil || l.connecting {
		return false
	}
	l.connecting = true
	return true
}
func (l *link) unreserve() {
	l.mu.Lock()
	l.connecting = false
	l.mu.Unlock()
}
func deviceName() string {
	name, _ := os.Hostname()
	if os.Getenv("BC_TEST_MODE") == "1" && testBuildName != "" {
		name = testBuildName
	}
	if os.Getenv("BC_TEST_MODE") == "1" && os.Getenv("BC_DEVICE_NAME") != "" {
		name = os.Getenv("BC_DEVICE_NAME")
	}
	if len(name) > 100 {
		name = name[:100]
	}
	return strings.Map(func(r rune) rune {
		if r < 32 || r == 127 {
			return -1
		}
		return r
	}, name)
}
func (l *link) attach(conn net.Conn, r *bufio.Reader, name string) {
	l.mu.Lock()
	l.conn = conn
	l.connecting = false
	l.mu.Unlock()
	l.emit(message{Type: "connected", Name: name})
	defer func() {
		conn.Close()
		l.mu.Lock()
		l.conn = nil
		l.mu.Unlock()
		l.emit(message{Type: "disconnected"})
	}()
	for {
		var m message
		if err := read(r, maxLine, &m); err != nil {
			return
		}
		if m.Type != "item" || !validItem(m) {
			return
		}
		l.emit(message{Type: "received", Kind: m.Kind, Data: m.Data})
	}
}
func (l *link) listen(address string) error {
	if !l.reserve() {
		return errors.New("link is already open")
	}
	defer l.unreserve()
	addr, err := localAddress(address)
	if err != nil {
		return err
	}
	cert, err := makeCertificate()
	if err != nil {
		return err
	}
	ln, err := net.ListenTCP("tcp", addr)
	if err != nil {
		return err
	}
	defer ln.Close()
	l.mu.Lock()
	l.listener = ln
	l.mu.Unlock()
	defer func() { l.mu.Lock(); l.listener = nil; l.mu.Unlock() }()
	deadline := time.Now().Add(inviteLifetime)
	if err = ln.SetDeadline(deadline); err != nil {
		return err
	}
	token, err := randomToken()
	if err != nil {
		return err
	}
	info, _ := json.Marshal(invitation{protocol, ln.Addr().String(), fingerprint(cert.Certificate[0]), token})
	l.emit(message{Type: "invite", Invite: "BC1-" + base64.RawURLEncoding.EncodeToString(info)})
	tlsCfg := &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS13}
	for {
		raw, err := ln.AcceptTCP()
		if err != nil {
			return err
		}
		if !validIP(raw.RemoteAddr().(*net.TCPAddr).IP) {
			raw.Close()
			continue
		}
		conn := tls.Server(raw, tlsCfg)
		_ = conn.SetDeadline(time.Now().Add(4 * time.Second))
		r := bufio.NewReader(conn)
		var hello message
		if err = read(r, 512, &hello); err != nil || hello.Type != "pair" || subtle.ConstantTimeCompare([]byte(hello.Invite), []byte(token)) != 1 {
			conn.Close()
			continue
		}
		if err = json.NewEncoder(conn).Encode(message{Type: "accepted", Name: deviceName()}); err != nil {
			conn.Close()
			continue
		}
		_ = ln.Close()
		_ = conn.SetDeadline(time.Time{})
		l.attach(conn, r, hello.Name)
		return nil
	}
}
func parseInvite(code string) (invitation, error) {
	var invite invitation
	code = strings.TrimSpace(code)
	if len(code) > 1024 || !strings.HasPrefix(code, "BC1-") {
		return invite, errors.New("invalid pairing invitation")
	}
	b, err := base64.RawURLEncoding.DecodeString(code[4:])
	if err != nil || json.Unmarshal(b, &invite) != nil || invite.Version != protocol {
		return invite, errors.New("invalid pairing invitation")
	}
	pin, err := hex.DecodeString(invite.Pin)
	token, tokenErr := base64.RawURLEncoding.DecodeString(invite.Token)
	addr, addrErr := localAddress(invite.Address)
	if err != nil || len(pin) != 32 || tokenErr != nil || len(token) != 32 || addrErr != nil || addr.Port == 0 {
		return invite, errors.New("invalid pairing invitation")
	}
	return invite, nil
}
func (l *link) pair(code string) error {
	if !l.reserve() {
		return errors.New("link is already open")
	}
	defer l.unreserve()
	invite, err := parseInvite(code)
	if err != nil {
		return err
	}
	cfg := &tls.Config{MinVersion: tls.VersionTLS13, InsecureSkipVerify: true,
		// Verification uses the certificate fingerprint exchanged in the one-use invitation.
		VerifyConnection: func(state tls.ConnectionState) error {
			if len(state.PeerCertificates) != 1 ||
				subtle.ConstantTimeCompare([]byte(fingerprint(state.PeerCertificates[0].Raw)), []byte(invite.Pin)) != 1 {
				return errors.New("device certificate does not match invitation")
			}
			return nil
		}}
	conn, err := tls.DialWithDialer(&net.Dialer{Timeout: 5 * time.Second}, "tcp", invite.Address, cfg)
	if err != nil {
		return err
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(5 * time.Second))
	if err = json.NewEncoder(conn).Encode(message{Type: "pair", Invite: invite.Token, Name: deviceName()}); err != nil {
		return err
	}
	r := bufio.NewReader(conn)
	var reply message
	if err = read(r, 512, &reply); err != nil || reply.Type != "accepted" {
		return errors.New("pairing was rejected or expired")
	}
	_ = conn.SetDeadline(time.Time{})
	l.attach(conn, r, reply.Name)
	return nil
}
func (l *link) send(m message) error {
	if !validItem(m) {
		return errors.New("unsupported clipboard content or size")
	}
	l.mu.Lock()
	conn := l.conn
	l.mu.Unlock()
	if conn == nil {
		return errors.New("no paired device is connected")
	}
	_ = conn.SetWriteDeadline(time.Now().Add(15 * time.Second))
	if err := json.NewEncoder(conn).Encode(message{Type: "item", Kind: m.Kind, Data: m.Data}); err != nil {
		conn.Close()
		return err
	}
	_ = conn.SetWriteDeadline(time.Time{})
	l.emit(message{Type: "sent"})
	return nil
}
func main() {
	if len(os.Args) == 3 && os.Args[1] == "--service" {
		if err := runDeviceService(os.Args[2]); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	if len(os.Args) > 1 && os.Args[1] == "--version" {
		fmt.Println("0.4.0")
		return
	}
	l := &link{}
	input := bufio.NewReader(os.Stdin)
	for {
		var m message
		if err := read(input, maxLine, &m); err != nil {
			if !errors.Is(err, io.EOF) {
				l.fail(err)
			}
			return
		}
		switch m.Type {
		case "listen":
			go func() {
				if err := l.listen(m.Address); err != nil {
					l.fail(err)
				}
			}()
		case "pair":
			go func() {
				if err := l.pair(m.Invite); err != nil {
					l.fail(err)
				}
			}()
		case "send":
			if err := l.send(m); err != nil {
				l.fail(err)
			}
		default:
			l.fail(errors.New("unknown command"))
		}
	}
}
