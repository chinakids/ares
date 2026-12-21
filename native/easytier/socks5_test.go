// Copyright (c) 2026 Ares contributors
// SPDX-License-Identifier: BSD-3-Clause

package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"

	corehost "github.com/easytier/easytier/easytier-go"
)

// TestManualModeSOCKS5 starts one node through the exported shim entry point
// and a second node in-process, then fetches an HTTP response from the second
// node's overlay address through the shim's authenticated loopback SOCKS5
// listener. No external network or EasyTier account is required.
func TestManualModeSOCKS5(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	host, err := corehost.New(ctx, corehost.Options{})
	if err != nil {
		t.Fatal(err)
	}
	defer host.Close(ctx)
	prefixB := netip.MustParsePrefix("10.199.0.2/24")
	configB, err := corehost.NewInstanceConfigBuilder("ares-et-test").
		NetworkSecret("ares-et-test-secret").
		Hostname("ares-et-b").
		IPv4(prefixB).
		AddListeners("tcp://127.0.0.1:11110").
		Build()
	if err != nil {
		t.Fatal(err)
	}
	nodeB, err := host.CreateInstance(ctx, configB)
	if err != nil {
		t.Fatal(err)
	}
	if err := nodeB.Start(ctx); err != nil {
		t.Fatal(err)
	}
	listener, err := nodeB.Listen("tcp4", ":8080")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				defer c.Close()
				_, _ = io.WriteString(c, "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
			}(conn)
		}
	}()

	config, _ := json.Marshal(startConfig{
		Mode:          "manual",
		NetworkName:   "ares-et-test",
		NetworkSecret: "ares-et-test-secret",
		Hostname:      "ares-et-a",
		IPv4:          "10.199.0.3/24",
		Peers:         []string{"tcp://127.0.0.1:11110"},
	})
	result := start(string(config))
	defer closeForTest()
	if !result.OK {
		t.Fatalf("start failed: %+v", result)
	}
	t.Logf("shim node: virtual=%s proxy=%s:%d", result.VirtualIP, result.ProxyHost, result.ProxyPort)

	var conn net.Conn
	var header = make([]byte, 10)
	deadline := time.Now().Add(25 * time.Second)
	for {
		var dialErr error
		conn, dialErr = net.DialTimeout("tcp4", net.JoinHostPort(result.ProxyHost, fmt.Sprint(result.ProxyPort)), 5*time.Second)
		if dialErr != nil {
			t.Fatal(dialErr)
		}
		_ = conn.SetDeadline(time.Now().Add(30 * time.Second))
		if _, err := conn.Write([]byte{5, 1, 2}); err != nil {
			t.Fatal(err)
		}
		reply := make([]byte, 2)
		if _, err := io.ReadFull(conn, reply); err != nil || reply[1] != 2 {
			t.Fatalf("greeting: %v %v", reply, err)
		}
		auth := []byte{1, byte(len(result.ProxyUsername))}
		auth = append(auth, result.ProxyUsername...)
		auth = append(auth, byte(len(result.ProxyPassword)))
		auth = append(auth, result.ProxyPassword...)
		if _, err := conn.Write(auth); err != nil {
			t.Fatal(err)
		}
		if _, err := io.ReadFull(conn, reply); err != nil || reply[1] != 0 {
			t.Fatalf("auth: %v %v", reply, err)
		}
		request := []byte{5, 1, 0, 3, byte(len("10.199.0.2"))}
		request = append(request, []byte("10.199.0.2")...)
		request = append(request, 0x1f, 0x90) // 8080
		if _, err := conn.Write(request); err != nil {
			t.Fatal(err)
		}
		if _, err := io.ReadFull(conn, header); err != nil {
			t.Fatalf("connect read: %v", err)
		}
		if header[1] == 0 {
			break
		}
		_ = conn.Close()
		if time.Now().After(deadline) {
			t.Fatalf("connect: %v", header)
		}
		time.Sleep(500 * time.Millisecond)
	}
	defer conn.Close()
	if _, err := conn.Write([]byte("GET / HTTP/1.1\r\nHost: 10.199.0.2\r\nConnection: close\r\n\r\n")); err != nil {
		t.Fatal(err)
	}
	body, err := io.ReadAll(conn)
	if err != nil {
		t.Fatal(err)
	}
	if len(body) == 0 {
		t.Fatal("empty response through SOCKS5")
	}
	t.Logf("response: %q", string(body))
}

func TestDialWithRetryWaitsForRoute(t *testing.T) {
	readyAt := time.Now().Add(300 * time.Millisecond)
	var dials atomic.Int32
	server := &socks5Server{
		ready: func(context.Context, string) bool {
			return !time.Now().Before(readyAt)
		},
		dial: func(context.Context, string) (net.Conn, error) {
			if dials.Add(1) == 1 {
				return nil, errors.New("first attempt fails")
			}
			left, right := net.Pipe()
			go func() {
				_, _ = io.Copy(io.Discard, right)
				_ = right.Close()
			}()
			return left, nil
		},
	}
	start := time.Now()
	conn, err := server.dialWithRetry("10.144.0.4:9119", 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	if dials.Load() != 2 {
		t.Fatalf("dials = %d, want 2", dials.Load())
	}
	if elapsed := time.Since(start); elapsed < 300*time.Millisecond || elapsed > 2*time.Second {
		t.Fatalf("elapsed = %v, want route wait plus one quick retry", elapsed)
	}
}

func TestDialWithRetryGivesUpWhenRouteNeverArrives(t *testing.T) {
	var dials atomic.Int32
	server := &socks5Server{
		ready: func(context.Context, string) bool { return false },
		dial: func(context.Context, string) (net.Conn, error) {
			dials.Add(1)
			return nil, errors.New("should not dial")
		},
	}
	start := time.Now()
	if _, err := server.dialWithRetry("10.144.0.4:9119", 300*time.Millisecond); err == nil {
		t.Fatal("expected route timeout")
	}
	if dials.Load() != 0 {
		t.Fatalf("dialed %d times without a route", dials.Load())
	}
	if elapsed := time.Since(start); elapsed > 2*time.Second {
		t.Fatalf("elapsed = %v, want budget-bounded", elapsed)
	}
}
