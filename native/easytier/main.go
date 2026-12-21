// Copyright (c) 2026 Ares contributors
// SPDX-License-Identifier: BSD-3-Clause

// ares_easytier is a deliberately small embedded EasyTier C ABI. It runs the
// wasm32-wasip1 build of easytier-core in-process through easytier-go (wazero)
// and exposes an authenticated loopback SOCKS5 listener dialing through the
// EasyTier overlay. It never creates a TUN, VpnService, or system route.
package main

/*
#include <stdlib.h>
#include <string.h>
*/
import "C"

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
	"unsafe"

	corehost "github.com/easytier/easytier/easytier-go"
)

const proxyUsername = "ares"

type startConfig struct {
	Mode          string   `json:"mode"`
	ConfigServer  string   `json:"config_server"`
	MachineID     string   `json:"machine_id"`
	SecureMode    bool     `json:"secure_mode"`
	NetworkName   string   `json:"network_name"`
	NetworkSecret string   `json:"network_secret"`
	Hostname      string   `json:"hostname"`
	IPv4          string   `json:"ipv4"`
	Peers         []string `json:"peers"`
}

type startResult struct {
	OK            bool   `json:"ok"`
	State         string `json:"state"`
	VirtualIP     string `json:"virtual_ip,omitempty"`
	ProxyHost     string `json:"proxy_host,omitempty"`
	ProxyPort     int    `json:"proxy_port,omitempty"`
	ProxyUsername string `json:"proxy_username,omitempty"`
	ProxyPassword string `json:"proxy_password,omitempty"`
	Error         string `json:"error,omitempty"`
}

type statusResult struct {
	OK            bool   `json:"ok"`
	State         string `json:"state"`
	VirtualIP     string `json:"virtual_ip,omitempty"`
	LastDialError string `json:"last_dial_error,omitempty"`
	Error         string `json:"error,omitempty"`
}

var dialErrorState struct {
	sync.Mutex
	message string
}

func recordDialError(err error) {
	if err == nil {
		return
	}
	message := err.Error()
	if len(message) > 200 {
		message = message[:200]
	}
	dialErrorState.Lock()
	dialErrorState.message = message
	dialErrorState.Unlock()
}

func clearDialError() {
	dialErrorState.Lock()
	dialErrorState.message = ""
	dialErrorState.Unlock()
}

func lastDialError() string {
	dialErrorState.Lock()
	defer dialErrorState.Unlock()
	return dialErrorState.message
}

var processNode struct {
	sync.Mutex
	host     *corehost.Host
	web      *corehost.WebClient
	instance *corehost.Instance
	cancel   context.CancelFunc
	proxy    net.Listener
	addr     string
	cred     string
	virtual  string
}

func jsonResult(v any) *C.char {
	raw, err := json.Marshal(v)
	if err != nil {
		return C.CString(`{"ok":false,"error":"status_unavailable"}`)
	}
	return C.CString(string(raw))
}

func randomCredential() (string, error) {
	var raw [32]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(raw[:]), nil
}

func stateName(state corehost.State) string {
	switch state {
	case corehost.StateCreated:
		return "created"
	case corehost.StateStarting:
		return "starting"
	case corehost.StateRunning:
		return "running"
	case corehost.StateStopping:
		return "stopping"
	case corehost.StateStopped:
		return "stopped"
	default:
		return "unknown"
	}
}

func validHostname(value string) bool {
	if value == "" || len(value) > 253 {
		return false
	}
	for _, r := range value {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' ||
			r >= '0' && r <= '9' || r == '-' || r == '_' || r == '.') {
			return false
		}
	}
	return true
}

func virtualIPv4(ctx context.Context, instance *corehost.Instance) string {
	infoCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	info, err := instance.ShowNodeInfo(infoCtx)
	if err != nil || info == nil {
		return ""
	}
	return info.GetIpv4Addr()
}

// overlayRouteReady reports whether the instance routing table already has an
// entry covering address. Dialing before the first peer route is installed can
// hang until the whole attempt timeout, so the SOCKS listener waits for it.
func overlayRouteReady(ctx context.Context, instance *corehost.Instance, address string) bool {
	host, _, err := net.SplitHostPort(address)
	if err != nil {
		return true
	}
	ip, err := netip.ParseAddr(host)
	if err != nil || !ip.Is4() {
		// Only overlay IPv4 literals are gated; anything else lets Dial decide.
		return true
	}
	routes, err := instance.ListRoute(ctx)
	if err != nil {
		return false
	}
	for _, route := range routes {
		if route == nil || route.NextHopPeerId == 0 ||
			route.Ipv4Addr == nil || route.Ipv4Addr.Address == nil {
			continue
		}
		raw := route.Ipv4Addr.Address.Addr
		addr := netip.AddrFrom4([4]byte{
			byte(raw >> 24), byte(raw >> 16), byte(raw >> 8), byte(raw),
		})
		bits := int(route.Ipv4Addr.NetworkLength)
		if bits < 0 || bits > 32 {
			continue
		}
		prefix, err := addr.Prefix(bits)
		if err != nil {
			continue
		}
		if prefix.Contains(ip) {
			return true
		}
	}
	return false
}

func waitRunning(ctx context.Context, deadline time.Duration) (*corehost.Instance, error) {
	until := time.Now().Add(deadline)
	for {
		for _, instance := range processNode.host.Instances() {
			if instance.State() == corehost.StateRunning {
				return instance, nil
			}
		}
		if time.Now().After(until) {
			return nil, errors.New("start_timeout")
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(100 * time.Millisecond):
		}
	}
}

// start is synchronous by design; Dart invokes it on a helper isolate.
func start(configJSON string) startResult {
	processNode.Lock()
	defer processNode.Unlock()
	if processNode.host != nil {
		return startResult{Error: "already_started"}
	}
	var cfg startConfig
	if err := json.Unmarshal([]byte(configJSON), &cfg); err != nil {
		return startResult{Error: "invalid_configuration"}
	}
	if !validHostname(cfg.Hostname) {
		return startResult{Error: "invalid_configuration"}
	}
	manual := cfg.Mode == "manual"
	if !manual && cfg.Mode != "config_server" {
		return startResult{Error: "invalid_configuration"}
	}
	if manual {
		if strings.TrimSpace(cfg.NetworkName) == "" {
			return startResult{Error: "invalid_configuration"}
		}
		if _, err := netip.ParsePrefix(cfg.IPv4); err != nil {
			return startResult{Error: "invalid_configuration"}
		}
	} else {
		if strings.TrimSpace(cfg.ConfigServer) == "" || strings.TrimSpace(cfg.MachineID) == "" {
			return startResult{Error: "invalid_configuration"}
		}
		if !strings.HasPrefix(cfg.ConfigServer, "tcp://") && !strings.HasPrefix(cfg.ConfigServer, "udp://") {
			return startResult{Error: "invalid_configuration"}
		}
	}

	ctx, cancel := context.WithCancel(context.Background())
	host, err := corehost.New(ctx, corehost.Options{})
	if err != nil {
		cancel()
		return startResult{Error: "host_failed"}
	}
	processNode.host = host
	processNode.cancel = cancel
	// The Pro console pushes web-owned instances without [[peer]] entries; the
	// patched easytier-go host appends ARES_ET_PEERS so the core joins the
	// workspace peer graph (shared public node / relay) on start.
	if len(cfg.Peers) > 0 {
		_ = os.Setenv("ARES_ET_PEERS", strings.Join(cfg.Peers, ","))
	} else {
		_ = os.Unsetenv("ARES_ET_PEERS")
	}
	fail := func(code string) startResult {
		cancel()
		if processNode.proxy != nil {
			_ = processNode.proxy.Close()
		}
		if processNode.web != nil {
			_ = processNode.web.Close(context.Background())
		}
		if processNode.instance != nil {
			_ = processNode.instance.Close(context.Background())
		}
		_ = host.Close(context.Background())
		processNode.host = nil
		processNode.web = nil
		processNode.instance = nil
		processNode.cancel = nil
		processNode.proxy = nil
		processNode.addr = ""
		processNode.cred = ""
		processNode.virtual = ""
		return startResult{Error: code}
	}

	if manual {
		prefix, _ := netip.ParsePrefix(cfg.IPv4)
		builder := corehost.NewInstanceConfigBuilder(cfg.NetworkName).
			NetworkSecret(cfg.NetworkSecret).
			Hostname(cfg.Hostname).
			IPv4(prefix)
		if len(cfg.Peers) > 0 {
			builder = builder.AddPeers(cfg.Peers...)
		}
		instanceConfig, err := builder.Build()
		if err != nil {
			return fail("invalid_configuration")
		}
		instance, err := host.CreateInstance(ctx, instanceConfig)
		if err != nil {
			return fail("start_failed")
		}
		processNode.instance = instance
		if err := instance.Start(ctx); err != nil {
			return fail("start_failed")
		}
	} else {
		web, err := host.ConnectWebClient(ctx, corehost.WebClientOptions{
			Endpoint:   cfg.ConfigServer,
			MachineID:  cfg.MachineID,
			Hostname:   cfg.Hostname,
			SecureMode: cfg.SecureMode,
		})
		if err != nil {
			return fail("start_failed")
		}
		processNode.web = web
	}

	instance, err := waitRunning(ctx, 45*time.Second)
	if err != nil {
		return fail("start_timeout")
	}
	processNode.instance = instance
	virtual := virtualIPv4(ctx, instance)

	cred, err := randomCredential()
	if err != nil {
		return fail("credential_generation_failed")
	}
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return fail("loopback_failed")
	}
	server := &socks5Server{
		username: proxyUsername,
		password: cred,
		dial: func(dialCtx context.Context, address string) (net.Conn, error) {
			return instance.Dial(dialCtx, "tcp4", address)
		},
		ready: func(readyCtx context.Context, address string) bool {
			return overlayRouteReady(readyCtx, instance, address)
		},
	}
	processNode.proxy = ln
	processNode.addr = ln.Addr().String()
	processNode.cred = cred
	processNode.virtual = virtual
	go server.serve(ln)

	hostName, portText, err := net.SplitHostPort(processNode.addr)
	if err != nil {
		return fail("loopback_failed")
	}
	port, err := strconv.Atoi(portText)
	if err != nil {
		return fail("loopback_failed")
	}
	return startResult{
		OK: true, State: "running", VirtualIP: virtual,
		ProxyHost: hostName, ProxyPort: port,
		ProxyUsername: proxyUsername, ProxyPassword: cred,
	}
}

//export ares_et_start
func ares_et_start(configJSON *C.char) *C.char {
	return jsonResult(start(C.GoString(configJSON)))
}

//export ares_et_status_json
func ares_et_status_json() *C.char {
	processNode.Lock()
	defer processNode.Unlock()
	if processNode.host == nil || processNode.instance == nil {
		return jsonResult(statusResult{OK: true, State: "stopped"})
	}
	state := stateName(processNode.instance.State())
	virtual := processNode.virtual
	if state == "running" && virtual == "" {
		virtual = virtualIPv4(context.Background(), processNode.instance)
		processNode.virtual = virtual
	}
	return jsonResult(statusResult{
		OK: true, State: state, VirtualIP: virtual,
		LastDialError: lastDialError(),
	})
}

//export ares_et_close
func ares_et_close() *C.char {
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
	processNode.addr = ""
	processNode.cred = ""
	processNode.virtual = ""
	_ = os.Unsetenv("ARES_ET_PEERS")
	return jsonResult(statusResult{OK: true, State: "stopped"})
}

//export ares_et_free
func ares_et_free(ptr *C.char) {
	if ptr != nil {
		raw := unsafe.Pointer(ptr)
		length := C.strlen(ptr)
		C.memset(raw, 0, length)
		C.free(raw)
	}
}

func main() {}
