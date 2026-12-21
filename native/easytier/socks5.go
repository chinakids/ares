// Copyright (c) 2026 Ares contributors
// SPDX-License-Identifier: BSD-3-Clause

package main

import (
	"context"
	"crypto/subtle"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"time"
)

// socks5Server is a username/password SOCKS5 CONNECT listener whose dialer is
// the EasyTier overlay. The Dart layer applies the per-SavedConnection
// destination allow-list before a request reaches this listener.
type socks5Server struct {
	username string
	password string
	dial     func(ctx context.Context, address string) (net.Conn, error)
	// ready reports whether the overlay already has a route to address. When
	// set, a CONNECT waits for it instead of starting the first dial against a
	// route-less overlay, where it can burn the whole attempt timeout.
	ready func(ctx context.Context, address string) bool
}

func (s *socks5Server) serve(listener net.Listener) {
	for {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		go s.handle(conn)
	}
}

func (s *socks5Server) dialWithRetry(address string, budget time.Duration) (net.Conn, error) {
	deadline := time.Now().Add(budget)
	waitingRoute := s.ready != nil
	var lastErr error
	for {
		if waitingRoute {
			readyCtx, readyCancel := context.WithTimeout(context.Background(), time.Second)
			ready := s.ready(readyCtx, address)
			readyCancel()
			if !ready {
				if time.Now().After(deadline) {
					return nil, errors.New("overlay route not ready")
				}
				time.Sleep(150 * time.Millisecond)
				continue
			}
			waitingRoute = false
		}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		remote, err := s.dial(ctx, address)
		cancel()
		if err == nil {
			return remote, nil
		}
		lastErr = err
		if time.Now().After(deadline) {
			return nil, lastErr
		}
		time.Sleep(150 * time.Millisecond)
	}
}

func (s *socks5Server) handle(conn net.Conn) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(30 * time.Second))
	if err := s.negotiate(conn); err != nil {
		return
	}
	address, err := s.readRequest(conn)
	if err != nil {
		return
	}
	// A freshly started overlay needs a moment before its routes reach the
	// target, so retry the overlay dial before rejecting the CONNECT.
	remote, err := s.dialWithRetry(address, 12*time.Second)
	if err != nil {
		recordDialError(err)
		_, _ = conn.Write([]byte{5, 5, 0, 1, 0, 0, 0, 0, 0, 0})
		return
	}
	clearDialError()
	defer remote.Close()
	if _, err := conn.Write([]byte{5, 0, 0, 1, 0, 0, 0, 0, 0, 0}); err != nil {
		return
	}
	_ = conn.SetDeadline(time.Time{})
	done := make(chan struct{}, 2)
	go func() { _, _ = io.Copy(remote, conn); done <- struct{}{} }()
	go func() { _, _ = io.Copy(conn, remote); done <- struct{}{} }()
	<-done
}

func (s *socks5Server) negotiate(conn net.Conn) error {
	header := make([]byte, 2)
	if _, err := io.ReadFull(conn, header); err != nil {
		return err
	}
	if header[0] != 5 || header[1] == 0 {
		return errors.New("bad greeting")
	}
	methods := make([]byte, int(header[1]))
	if _, err := io.ReadFull(conn, methods); err != nil {
		return err
	}
	offersUserPass := false
	for _, method := range methods {
		if method == 2 {
			offersUserPass = true
		}
	}
	if !offersUserPass {
		_, _ = conn.Write([]byte{5, 0xff})
		return errors.New("user/pass not offered")
	}
	if _, err := conn.Write([]byte{5, 2}); err != nil {
		return err
	}
	auth := make([]byte, 2)
	if _, err := io.ReadFull(conn, auth); err != nil {
		return err
	}
	if auth[0] != 1 {
		return errors.New("bad auth version")
	}
	user := make([]byte, int(auth[1]))
	if _, err := io.ReadFull(conn, user); err != nil {
		return err
	}
	length := make([]byte, 1)
	if _, err := io.ReadFull(conn, length); err != nil {
		return err
	}
	password := make([]byte, int(length[0]))
	if _, err := io.ReadFull(conn, password); err != nil {
		return err
	}
	okUser := subtle.ConstantTimeCompare(user, []byte(s.username)) == 1
	okPass := subtle.ConstantTimeCompare(password, []byte(s.password)) == 1
	if !okUser || !okPass {
		_, _ = conn.Write([]byte{1, 1})
		return errors.New("bad credentials")
	}
	_, err := conn.Write([]byte{1, 0})
	return err
}

// readRequest parses a CONNECT request for an IPv4 literal or a domain that
// parses as one. EasyTier overlay addresses are IPv4 literals.
func (s *socks5Server) readRequest(conn net.Conn) (string, error) {
	header := make([]byte, 4)
	if _, err := io.ReadFull(conn, header); err != nil {
		return "", err
	}
	if header[0] != 5 || header[1] != 1 || header[2] != 0 {
		return "", errors.New("unsupported request")
	}
	var host string
	switch header[3] {
	case 1:
		raw := make([]byte, 4)
		if _, err := io.ReadFull(conn, raw); err != nil {
			return "", err
		}
		host = net.IP(raw).String()
	case 3:
		length := make([]byte, 1)
		if _, err := io.ReadFull(conn, length); err != nil {
			return "", err
		}
		raw := make([]byte, int(length[0]))
		if _, err := io.ReadFull(conn, raw); err != nil {
			return "", err
		}
		addr, err := netip.ParseAddr(string(raw))
		if err != nil || !addr.Is4() {
			return "", errors.New("overlay destination must be an IPv4 literal")
		}
		host = addr.String()
	case 4:
		raw := make([]byte, 16)
		if _, err := io.ReadFull(conn, raw); err != nil {
			return "", err
		}
		addr, ok := netip.AddrFrom16([16]byte(raw)).Unmap(), true
		if !ok || !addr.Is4() {
			return "", errors.New("overlay destination must be an IPv4 literal")
		}
		host = addr.String()
	default:
		return "", errors.New("unsupported address type")
	}
	portRaw := make([]byte, 2)
	if _, err := io.ReadFull(conn, portRaw); err != nil {
		return "", err
	}
	port := binary.BigEndian.Uint16(portRaw)
	if port == 0 {
		return "", errors.New("empty port")
	}
	return net.JoinHostPort(host, itoa(int(port))), nil
}

func itoa(value int) string {
	if value == 0 {
		return "0"
	}
	var buffer [8]byte
	index := len(buffer)
	for value > 0 {
		index--
		buffer[index] = byte('0' + value%10)
		value /= 10
	}
	return string(buffer[index:])
}
