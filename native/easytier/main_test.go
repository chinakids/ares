// Copyright (c) 2026 Ares contributors
// SPDX-License-Identifier: BSD-3-Clause

package main

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"testing"
	"time"
)

// TestConfigServerLive is an opt-in live test. It connects a fresh node to an
// EasyTier Pro configuration server and fetches an HTTP resource through the
// loopback SOCKS5 listener:
//
//	ET_TEST_CONFIG_SERVER='tcp://host:22020/etk_...' \
//	ET_TEST_MACHINE_ID='<uuid>' ET_TEST_TARGET='10.144.0.4:9119' \
//	go test -run TestConfigServerLive -v .
func TestConfigServerLive(t *testing.T) {
	endpoint := os.Getenv("ET_TEST_CONFIG_SERVER")
	machineID := os.Getenv("ET_TEST_MACHINE_ID")
	target := os.Getenv("ET_TEST_TARGET")
	if endpoint == "" || machineID == "" || target == "" {
		t.Skip("set ET_TEST_CONFIG_SERVER, ET_TEST_MACHINE_ID and ET_TEST_TARGET")
	}
	config, _ := json.Marshal(startConfig{
		Mode:         "config_server",
		ConfigServer: endpoint,
		MachineID:    machineID,
		Hostname:     "ares-android",
		SecureMode:   true,
	})
	result := start(configJSONString(config))
	defer closeForTest()
	if !result.OK {
		t.Fatalf("start failed: %+v", result)
	}
	t.Logf("started: virtual_ip=%s proxy=%s:%d", result.VirtualIP, result.ProxyHost, result.ProxyPort)

	conn, err := net.DialTimeout("tcp4", net.JoinHostPort(result.ProxyHost, fmt.Sprint(result.ProxyPort)), 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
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
	host, portText, _ := net.SplitHostPort(target)
	port := 0
	fmt.Sscanf(portText, "%d", &port)
	request := []byte{5, 1, 0, 1}
	for _, part := range splitIPv4(host) {
		request = append(request, part)
	}
	request = append(request, byte(port>>8), byte(port))
	if _, err := conn.Write(request); err != nil {
		t.Fatal(err)
	}
	header := make([]byte, 10)
	if _, err := io.ReadFull(conn, header); err != nil || header[1] != 0 {
		t.Fatalf("connect: %v %v", header, err)
	}
	if _, err := conn.Write([]byte("GET / HTTP/1.1\r\nHost: " + host + "\r\nConnection: close\r\n\r\n")); err != nil {
		t.Fatal(err)
	}
	body, err := io.ReadAll(conn)
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("response: %q", string(body))
	if len(body) == 0 {
		t.Fatal("empty HTTP response through SOCKS5")
	}
}

func configJSONString(raw []byte) string { return string(raw) }

func closeForTest() {
	processNode.Lock()
	defer processNode.Unlock()
	if processNode.proxy != nil {
		_ = processNode.proxy.Close()
	}
	if processNode.cancel != nil {
		processNode.cancel()
	}
	if processNode.web != nil {
		_ = processNode.web.Close(context.Background())
	}
	if processNode.instance != nil {
		_ = processNode.instance.Close(context.Background())
	}
	if processNode.host != nil {
		_ = processNode.host.Close(context.Background())
	}
	processNode.host = nil
	processNode.web = nil
	processNode.instance = nil
	processNode.cancel = nil
	processNode.proxy = nil
}

func splitIPv4(host string) [4]byte {
	var out [4]byte
	ip := net.ParseIP(host).To4()
	copy(out[:], ip)
	return out
}

var _ = binary.BigEndian
