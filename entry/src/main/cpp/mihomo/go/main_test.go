package main

import (
	"bufio"
	"encoding/base64"
	"encoding/json"
	"fmt"
	MR "github.com/metacubex/mihomo/component/resolver"
	D "github.com/miekg/dns"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
)

func TestNativeProxyAuthenticatesAndUsesMihomoOutbound(t *testing.T) {
	var routed atomic.Int32
	upstream := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		if request.Method != http.MethodConnect || request.Host != "example.test:80" {
			t.Errorf("unexpected proxy request: %s %s", request.Method, request.Host)
			http.Error(writer, "wrong target", 400)
			return
		}
		routed.Add(1)
		connection, buffer, err := writer.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		defer connection.Close()
		_, _ = buffer.WriteString("HTTP/1.1 200 Connection Established\r\n\r\n")
		_ = buffer.Flush()
		forwarded, err := http.ReadRequest(buffer.Reader)
		if err != nil {
			return
		}
		if forwarded.Header.Get("Proxy-Authorization") != "" {
			t.Error("loopback credentials leaked upstream")
		}
		_, _ = io.WriteString(connection, "HTTP/1.1 200 OK\r\nContent-Length: 13\r\n\r\nthrough-node!")
	}))
	defer upstream.Close()
	host, port, _ := net.SplitHostPort(strings.TrimPrefix(upstream.URL, "http://"))
	oldResolver := MR.SystemResolver
	var lookups atomic.Int32
	packet, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	dnsServer := &D.Server{PacketConn: packet, Handler: D.HandlerFunc(func(w D.ResponseWriter, request *D.Msg) {
		response := new(D.Msg)
		response.SetReply(request)
		for _, question := range request.Question {
			if question.Name != "proxy.system.test." {
				t.Errorf("unexpected system lookup")
			}
			if question.Qtype == D.TypeA {
				lookups.Add(1)
				response.Answer = append(response.Answer, &D.A{Hdr: D.RR_Header{Name: question.Name, Rrtype: D.TypeA, Class: D.ClassINET, Ttl: 1}, A: net.ParseIP(host)})
			}
		}
		_ = w.WriteMsg(response)
	})}
	go func() { _ = dnsServer.ActivateAndServe() }()
	defer dnsServer.Shutdown()
	lookup := resolverForServers([]string{packet.LocalAddr().String()})
	MR.SystemResolver = &systemAddressResolver{Resolver: oldResolver, lookup: lookup.LookupNetIP}
	defer func() { MR.SystemResolver = oldResolver }()
	content := base64.RawURLEncoding.EncodeToString([]byte(fmt.Sprintf("http://%s:%s#local%%09test", "proxy.system.test", port)))
	m := &manager{connections: make(map[net.Conn]bool)}
	defer m.stop()
	config, _ := json.Marshal(startConfig{SubscriptionContent: content, Mode: "global"})
	state, err := m.start(string(config))
	if err != nil {
		t.Fatal(err)
	}
	if state.SelectedNode != "local\ttest" {
		t.Fatal("node name was changed")
	}
	endpoint := fmt.Sprintf("http://127.0.0.1:%d", state.Port)
	proxyURL, _ := url.Parse(endpoint)
	client := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)}}
	response, err := client.Get("http://example.test/path")
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if response.StatusCode != 407 || routed.Load() != 0 {
		t.Fatal("unauthenticated loopback traffic was accepted")
	}
	proxyURL.User = url.UserPassword(state.Username, state.Password)
	client = &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)}}
	response, err = client.Get("http://example.test/path")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(response.Body)
	response.Body.Close()
	client.CloseIdleConnections()
	if string(body) != "through-node!" || routed.Load() != 1 || lookups.Load() == 0 {
		t.Fatalf("request did not traverse Mihomo node: %q / %d", body, routed.Load())
	}
	status, _ := json.Marshal(m.status())
	if strings.Contains(string(status), state.Password) || strings.Contains(string(status), state.Username) {
		t.Fatal("status exposes loopback credentials")
	}
	badConfig, _ := json.Marshal(startConfig{SubscriptionContent: "http://node.example:8080#valid\nssr://broken", Mode: "global"})
	_, err = m.start(string(badConfig))
	if err == nil || !m.status().Running {
		t.Fatal("invalid update changed running proxy")
	}
	if state.Port != m.listener.Addr().(*net.TCPAddr).Port {
		t.Fatal("invalid update replaced listener")
	}
	m.stop()
	connection, err := net.Dial("tcp", strings.TrimPrefix(endpoint, "http://"))
	if err == nil {
		connection.Close()
		t.Fatal("stop left the listener open")
	}
}

func TestPrivateDirectAndNodeValidation(t *testing.T) {
	for _, host := range []string{"localhost", "api.local", "127.0.0.1", "192.168.4.5", "::1", "fe80::1"} {
		if !directHost(host, "global") {
			t.Fatalf("private host routed to node: %s", host)
		}
	}
	if !directHost("api.deepseek.com", "rule") || directHost("api.deepseek.com", "global") || directHost("deepseek.com.attacker.test", "rule") {
		t.Fatal("domain route matching failed")
	}
	for _, content := range []string{
		"proxies: [{name: duplicate, type: http, server: localhost, port: 8080}, {name: duplicate, type: http, server: localhost, port: 8080}]",
		"proxies: [{name: AgentGo, type: http, server: localhost, port: 8080}]",
		"proxies: [{name: a, type: http, server: localhost, port: 8080, private-key: /data/secret}]",
		"proxies: [{name: a, type: http, server: localhost, port: 8080, PRIVATE_KEY: /data/secret}]",
		"proxies: [{name: a, type: http, server: localhost, port: 8080, Server: other-host}]",
		"proxies: [{name: a, type: vless, server: localhost, port: 8080, ws-opts: {private-key: /data/secret}}]",
	} {
		if set, err := parseNodes(content); err == nil {
			set.close()
			t.Fatal("unsafe nodes accepted")
		}
	}
}

func TestConnectPreservesBufferedBytes(t *testing.T) {
	origin, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer origin.Close()
	go func() {
		connection, err := origin.Accept()
		if err != nil {
			return
		}
		defer connection.Close()
		body := make([]byte, 4)
		_, _ = io.ReadFull(connection, body)
		_, _ = connection.Write(body)
	}()
	m := &manager{connections: make(map[net.Conn]bool)}
	defer m.stop()
	config, _ := json.Marshal(startConfig{SubscriptionContent: "proxies: [{name: unused, type: http, server: 127.0.0.1, port: 9}]", Mode: "global"})
	state, err := m.start(string(config))
	if err != nil {
		t.Fatal(err)
	}
	connection, err := net.Dial("tcp", fmt.Sprintf("127.0.0.1:%d", state.Port))
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	auth := base64.StdEncoding.EncodeToString([]byte(state.Username + ":" + state.Password))
	_, _ = fmt.Fprintf(connection, "CONNECT %s HTTP/1.1\r\nHost: %s\r\nProxy-Authorization: Basic %s\r\n\r\nping", origin.Addr(), origin.Addr(), auth)
	buffer := bufio.NewReader(connection)
	response, err := http.ReadResponse(buffer, &http.Request{Method: http.MethodConnect})
	if err != nil || response.StatusCode != 200 {
		t.Fatalf("CONNECT failed: %v", err)
	}
	body := make([]byte, 4)
	if _, err = io.ReadFull(buffer, body); err != nil || string(body) != "ping" {
		t.Fatal("CONNECT discarded buffered payload")
	}
}

func TestNetworkResolverRejectsMissingOrInvalidServers(t *testing.T) {
	for _, addresses := range [][]string{nil, {"dns.example"}, {"0.0.0.0"}, {"224.0.0.1"}, {"127.0.0.1:53"}} {
		if _, err := networkResolver(addresses); err == nil {
			t.Fatal("invalid network resolver accepted")
		}
	}
	if r, err := networkResolver([]string{"192.0.2.53", "2001:db8::53"}); err != nil || !r.PreferGo {
		t.Fatal("valid network DNS rejected")
	}
}
