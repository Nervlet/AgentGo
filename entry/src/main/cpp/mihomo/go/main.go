// AgentGo embeds Mihomo outbound adapters only. No TUN, system proxy, DNS listener,
// controller, downloaded rules, or executable subscription plugins are initialized.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"
	"unsafe"

	"github.com/metacubex/mihomo/adapter"
	subscription "github.com/metacubex/mihomo/component/agentgosubscription"
	"github.com/metacubex/mihomo/component/ca"
	MR "github.com/metacubex/mihomo/component/resolver"
	MC "github.com/metacubex/mihomo/constant"
	ML "github.com/metacubex/mihomo/log"
	"go.yaml.in/yaml/v3"
)

const coreVersion = "1.19.31"
const maxSubscription = 512 * 1024

var platformTarget = ""

// Address lookups use DNS servers obtained by ArkTS from the active OHOS network.
// Go's pure resolver avoids Linux libc resolver assumptions in the OHOS process.
// Keep upstream DNS-record handling (for example ECH).
var activeDNS atomic.Pointer[net.Resolver]

func systemLookup(ctx context.Context, network, host string) ([]netip.Addr, error) {
	r := activeDNS.Load()
	if r == nil {
		return nil, errors.New("AGENTGO_PROXY_DNS_UNAVAILABLE")
	}
	return r.LookupNetIP(ctx, network, host)
}
func networkResolver(addresses []string) (*net.Resolver, error) {
	if len(addresses) == 0 || len(addresses) > 16 {
		return nil, errors.New("AGENTGO_PROXY_DNS_UNAVAILABLE")
	}
	servers := make([]string, 0, len(addresses))
	for _, address := range addresses {
		ip, err := netip.ParseAddr(address)
		if err != nil || ip.IsUnspecified() || ip.IsMulticast() {
			return nil, errors.New("AGENTGO_PROXY_DNS_UNAVAILABLE")
		}
		servers = append(servers, net.JoinHostPort(ip.String(), "53"))
	}
	return resolverForServers(servers), nil
}
func resolverForServers(servers []string) *net.Resolver {
	var next atomic.Uint64
	return &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
		address := servers[(next.Add(1)-1)%uint64(len(servers))]
		return (&net.Dialer{}).DialContext(ctx, network, address)
	}}
}

type systemAddressResolver struct {
	MR.Resolver
	lookup func(context.Context, string, string) ([]netip.Addr, error)
}

func (r *systemAddressResolver) LookupIP(ctx context.Context, host string) ([]netip.Addr, error) {
	return r.lookup(ctx, "ip", host)
}
func (r *systemAddressResolver) LookupIPv4(ctx context.Context, host string) ([]netip.Addr, error) {
	return r.lookup(ctx, "ip4", host)
}
func (r *systemAddressResolver) LookupIPv6(ctx context.Context, host string) ([]netip.Addr, error) {
	return r.lookup(ctx, "ip6", host)
}
func init() {
	if platformTarget == "ohos" {
		MR.SystemResolver = &systemAddressResolver{Resolver: MR.SystemResolver, lookup: systemLookup}
	}
}

type startConfig struct {
	DNSServers          []string `json:"dnsServers"`
	HomeDir             string   `json:"homeDir"`
	CADirectory         string   `json:"caDirectory"`
	SubscriptionContent string   `json:"subscriptionContent"`
	Mode                string   `json:"mode"`
	SelectedNode        string   `json:"selectedNode"`
}

// The ArkTS caller obtains this path from certificateManager.getCertificateStorePath.
// The subscription cannot supply a CA location or modify the system trust store.
func installSystemRoots(directory string) error {
	if directory == "" {
		if platformTarget == "ohos" {
			return errors.New("AGENTGO_PROXY_CA_PATH_UNAVAILABLE")
		}
		return nil // Host integration tests use the host system certificate store.
	}
	if !filepath.IsAbs(directory) || strings.ContainsRune(directory, '\x00') {
		return errors.New("AGENTGO_PROXY_CA_PATH_INVALID")
	}
	entries, err := os.ReadDir(directory)
	if err != nil || len(entries) > 4096 {
		return errors.New("AGENTGO_PROXY_CA_READ_FAILED")
	}
	certificates := make([][]byte, 0, len(entries))
	pool := x509.NewCertPool()
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		file := filepath.Join(directory, entry.Name())
		info, err := os.Stat(file)
		if err != nil || !info.Mode().IsRegular() || info.Size() > 1024*1024 {
			continue
		}
		data, err := os.ReadFile(file)
		if err != nil {
			continue
		}
		if pool.AppendCertsFromPEM(data) {
			certificates = append(certificates, data)
		} else if certificate, err := x509.ParseCertificate(data); err == nil {
			pool.AddCert(certificate)
			certificates = append(certificates, data)
		}
	}
	if len(certificates) == 0 {
		return errors.New("AGENTGO_PROXY_CA_EMPTY")
	}
	ca.DisableSystemCa = true
	ca.DisableEmbedCa = true
	ca.ResetCertificate()
	for _, certificate := range certificates {
		if ca.AddCertificate(string(certificate)) != nil {
			return errors.New("AGENTGO_PROXY_CA_LOAD_FAILED")
		}
	}
	return nil
}

type nodeInfo struct {
	Name  string `json:"name"`
	Type  string `json:"type"`
	Delay int64  `json:"delay"`
}
type snapshot struct {
	Running      bool       `json:"running"`
	Port         int        `json:"port,omitempty"`
	Username     string     `json:"username,omitempty"`
	Password     string     `json:"password,omitempty"`
	Nodes        []nodeInfo `json:"nodes"`
	SelectedNode string     `json:"selectedNode"`
	Mode         string     `json:"mode"`
	Version      string     `json:"version"`
}
type nodeSet struct {
	nodes map[string]MC.Proxy
	info  []nodeInfo
	refs  sync.WaitGroup
}

func (set *nodeSet) close() {
	set.refs.Wait()
	for _, node := range set.nodes {
		_ = node.Close()
	}
}

type manager struct {
	control                            sync.Mutex
	mu                                 sync.Mutex
	set                                *nodeSet
	selected, mode, username, password string
	server                             *http.Server
	listener                           net.Listener
	connections                        map[net.Conn]bool
}

var runtimeProxy = &manager{connections: make(map[net.Conn]bool)}

var domesticDomains = []string{"cn", "aliyuncs.com", "aliyun.com", "volces.com", "volcengine.com", "deepseek.com", "moonshot.ai", "moonshot.cn", "bigmodel.cn", "minimaxi.com", "minimax.io", "baidu.com", "bcebos.com", "tencent.com", "myqcloud.com", "qq.com", "huaweicloud.com", "huawei.com", "gitee.com", "npmmirror.com"}

func textSafe(value string) bool {
	return value != "" && len([]rune(value)) <= 160 && !strings.ContainsFunc(value, func(r rune) bool { return r != '\t' && unicode.IsControl(r) })
}
func validateFields(value any, depth int) bool {
	if depth > 32 {
		return false
	}
	switch node := value.(type) {
	case map[string]any:
		seen := make(map[string]bool)
		for key, child := range node {
			canonical := strings.ReplaceAll(strings.ToLower(key), "_", "-")
			if seen[canonical] {
				return false
			}
			seen[canonical] = true
			switch canonical {
			case "interface-name", "routing-mark", "dialer-proxy", "plugin", "plugin-opts", "private-key-file", "certificate", "private-key", "ca", "ca-str":
				return false
			}
			if !validateFields(child, depth+1) {
				return false
			}
		}
	case []any:
		for _, child := range node {
			if !validateFields(child, depth+1) {
				return false
			}
		}
	case map[any]any:
		return false
	}
	return true
}
func parseNodes(content string) (*nodeSet, error) {
	if len(content) == 0 || len(content) > maxSubscription {
		return nil, errors.New("AGENTGO_PROXY_CONFIG_CONTENT")
	}
	normalized, err := subscription.Normalize(content)
	if err != nil {
		return nil, err
	}
	var document struct {
		Proxies []map[string]any `yaml:"proxies"`
	}
	if yaml.Unmarshal([]byte(normalized), &document) != nil || len(document.Proxies) == 0 || len(document.Proxies) > 1000 {
		return nil, errors.New("AGENTGO_PROXY_NODE_COUNT")
	}
	set := &nodeSet{nodes: make(map[string]MC.Proxy), info: []nodeInfo{}}
	failed := true
	defer func() {
		if failed {
			set.close()
		}
	}()
	allowed := map[string]bool{"ss": true, "ssr": true, "vmess": true, "vless": true, "trojan": true, "hysteria": true, "hysteria2": true, "tuic": true, "socks5": true, "http": true, "snell": true, "anytls": true, "mieru": true}
	for _, node := range document.Proxies {
		name, _ := node["name"].(string)
		kind, _ := node["type"].(string)
		host, _ := node["server"].(string)
		port, portOK := node["port"].(int)
		if !textSafe(name) || name == "DIRECT" || name == "REJECT" || name == "GLOBAL" || name == "AgentGo" || set.nodes[name] != nil {
			return nil, errors.New("AGENTGO_PROXY_NODE_NAME")
		}
		if !allowed[kind] {
			return nil, errors.New("AGENTGO_PROXY_NODE_TYPE")
		}
		if host == "" || len(host) > 253 || strings.ContainsAny(host, " /\\\t\r\n\x00") || !portOK || port < 1 || port > 65535 {
			return nil, errors.New("AGENTGO_PROXY_NODE_ADDRESS")
		}
		if !validateFields(node, 0) {
			return nil, errors.New("AGENTGO_PROXY_NODE_EXTENSION")
		}
		proxy, err := adapter.ParseProxy(node)
		if err != nil {
			return nil, errors.New("AGENTGO_PROXY_NODE_PARAMETERS")
		}
		set.nodes[name] = proxy
		set.info = append(set.info, nodeInfo{name, kind, -1})
	}
	failed = false
	return set, nil
}
func token() (string, error) {
	data := make([]byte, 24)
	if _, err := rand.Read(data); err != nil {
		return "", errors.New("AGENTGO_PROXY_AUTH_GENERATION")
	}
	return hex.EncodeToString(data), nil
}
func (m *manager) snapshotLocked(credentials bool) snapshot {
	s := snapshot{Running: m.server != nil, Version: coreVersion, Nodes: []nodeInfo{}, SelectedNode: m.selected, Mode: m.mode}
	if m.set != nil {
		s.Nodes = append(s.Nodes, m.set.info...)
	}
	if credentials && m.listener != nil {
		s.Port = m.listener.Addr().(*net.TCPAddr).Port
		s.Username = m.username
		s.Password = m.password
	}
	return s
}
func (m *manager) status() snapshot { m.mu.Lock(); defer m.mu.Unlock(); return m.snapshotLocked(false) }
func (m *manager) start(raw string) (snapshot, error) {
	m.control.Lock()
	defer m.control.Unlock()
	var cfg startConfig
	if len(raw) > 6*maxSubscription+16384 || json.Unmarshal([]byte(raw), &cfg) != nil || (cfg.Mode != "rule" && cfg.Mode != "global") {
		return snapshot{}, errors.New("AGENTGO_PROXY_CONFIG_INVALID")
	}
	if err := installSystemRoots(cfg.CADirectory); err != nil {
		return snapshot{}, err
	}
	set, err := parseNodes(cfg.SubscriptionContent)
	if err != nil {
		return snapshot{}, err
	}
	var nextDNS *net.Resolver
	if platformTarget == "ohos" {
		nextDNS, err = networkResolver(cfg.DNSServers)
		if err != nil {
			set.close()
			return snapshot{}, err
		}
	}
	selected := cfg.SelectedNode
	if selected == "" || set.nodes[selected] == nil {
		selected = set.info[0].Name
	}
	m.mu.Lock()
	if m.server == nil {
		username, e := token()
		if e != nil {
			m.mu.Unlock()
			set.close()
			return snapshot{}, e
		}
		password, e := token()
		if e != nil {
			m.mu.Unlock()
			set.close()
			return snapshot{}, e
		}
		listener, e := net.Listen("tcp4", "127.0.0.1:0")
		if e != nil {
			m.mu.Unlock()
			set.close()
			return snapshot{}, errors.New("AGENTGO_PROXY_LISTENER_FAILED")
		}
		m.username = username
		m.password = password
		m.listener = listener
		m.server = &http.Server{Handler: http.HandlerFunc(m.serveHTTP), ReadHeaderTimeout: 15 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 64 * 1024, ErrorLog: log.New(io.Discard, "", 0)}
		server := m.server
		go func() { _ = server.Serve(listener) }()
	}
	if nextDNS != nil {
		activeDNS.Store(nextDNS)
	}
	previous := m.set
	m.set = set
	m.selected = selected
	m.mode = cfg.Mode
	result := m.snapshotLocked(true)
	m.mu.Unlock()
	if previous != nil {
		go previous.close()
	}
	return result, nil
}
func (m *manager) stop() snapshot {
	m.control.Lock()
	defer m.control.Unlock()
	m.mu.Lock()
	server := m.server
	set := m.set
	m.server = nil
	m.listener = nil
	m.set = nil
	m.selected = ""
	m.username = ""
	m.password = ""
	for connection := range m.connections {
		_ = connection.Close()
	}
	m.connections = make(map[net.Conn]bool)
	result := m.snapshotLocked(false)
	m.mu.Unlock()
	if server != nil {
		_ = server.Close()
	}
	if set != nil {
		go set.close()
	}
	return result
}
func (m *manager) selectNode(name string) (snapshot, error) {
	m.control.Lock()
	defer m.control.Unlock()
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.set == nil || m.set.nodes[name] == nil {
		return snapshot{}, errors.New("AGENTGO_PROXY_NODE_MISSING")
	}
	m.selected = name
	return m.snapshotLocked(false), nil
}
func directHost(host, mode string) bool {
	host = strings.TrimSuffix(strings.ToLower(host), ".")
	if host == "localhost" || host == "local" || strings.HasSuffix(host, ".local") {
		return true
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		return ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast()
	}
	if mode == "rule" {
		for _, domain := range domesticDomains {
			if host == domain || strings.HasSuffix(host, "."+domain) {
				return true
			}
		}
	}
	return false
}
func dialNode(ctx context.Context, proxy MC.Proxy, address, mode string, forceProxy bool) (net.Conn, error) {
	host, _, err := net.SplitHostPort(address)
	if err != nil {
		return nil, err
	}
	if !forceProxy && directHost(host, mode) {
		var dialer net.Dialer
		return dialer.DialContext(ctx, "tcp", address)
	}
	metadata := &MC.Metadata{NetWork: MC.TCP, Type: MC.HTTP}
	if err = metadata.SetRemoteAddress(address); err != nil {
		return nil, err
	}
	return proxy.DialContext(ctx, metadata)
}
func (m *manager) acquire() (MC.Proxy, string, func(), bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.set == nil {
		return nil, "", nil, false
	}
	set := m.set
	set.refs.Add(1)
	return set.nodes[m.selected], m.mode, set.refs.Done, true
}
func (m *manager) authorized(request *http.Request) bool {
	header := request.Header.Get("Proxy-Authorization")
	if !strings.HasPrefix(header, "Basic ") {
		return false
	}
	decoded, err := base64.StdEncoding.DecodeString(strings.TrimPrefix(header, "Basic "))
	if err != nil {
		return false
	}
	m.mu.Lock()
	expected := m.username + ":" + m.password
	running := m.server != nil
	m.mu.Unlock()
	return running && subtle.ConstantTimeCompare(decoded, []byte(expected)) == 1
}
func removeHopHeaders(header http.Header) {
	for _, name := range strings.Split(header.Get("Connection"), ",") {
		header.Del(strings.TrimSpace(name))
	}
	for _, name := range []string{"Connection", "Proxy-Connection", "Proxy-Authorization", "Proxy-Authenticate", "Keep-Alive", "TE", "Trailer", "Transfer-Encoding", "Upgrade"} {
		header.Del(name)
	}
}
func (m *manager) serveHTTP(writer http.ResponseWriter, request *http.Request) {
	if !m.authorized(request) {
		writer.Header().Set("Proxy-Authenticate", `Basic realm="AgentGo"`)
		http.Error(writer, "Proxy authentication required", http.StatusProxyAuthRequired)
		return
	}
	proxy, mode, release, ok := m.acquire()
	if !ok {
		http.Error(writer, "Proxy unavailable", http.StatusServiceUnavailable)
		return
	}
	defer release()
	if request.Method == http.MethodConnect {
		ctx, cancel := context.WithTimeout(request.Context(), 30*time.Second)
		upstream, err := dialNode(ctx, proxy, request.Host, mode, false)
		cancel()
		if err != nil {
			http.Error(writer, "Proxy connection failed", http.StatusBadGateway)
			return
		}
		defer upstream.Close()
		hijacker, ok := writer.(http.Hijacker)
		if !ok {
			http.Error(writer, "Tunnel unavailable", http.StatusInternalServerError)
			return
		}
		client, buffer, err := hijacker.Hijack()
		if err != nil {
			return
		}
		defer client.Close()
		m.mu.Lock()
		if m.server == nil {
			m.mu.Unlock()
			return
		}
		m.connections[client] = true
		m.connections[upstream] = true
		m.mu.Unlock()
		defer func() { m.mu.Lock(); delete(m.connections, client); delete(m.connections, upstream); m.mu.Unlock() }()
		if _, err = buffer.WriteString("HTTP/1.1 200 Connection Established\r\n\r\n"); err != nil {
			return
		}
		if buffer.Flush() != nil {
			return
		}
		done := make(chan struct{})
		go func() { _, _ = io.Copy(upstream, buffer); _ = upstream.Close(); close(done) }()
		_, _ = io.Copy(client, upstream)
		_ = client.Close()
		<-done
		return
	}
	if request.URL.Scheme != "http" || request.URL.Host == "" || request.URL.User != nil {
		http.Error(writer, "HTTP proxy requests require an absolute URL", http.StatusBadRequest)
		return
	}
	outbound := request.Clone(request.Context())
	outbound.RequestURI = ""
	removeHopHeaders(outbound.Header)
	transport := &http.Transport{Proxy: nil, DisableKeepAlives: true, ResponseHeaderTimeout: 60 * time.Second, DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
		return dialNode(ctx, proxy, address, mode, false)
	}}
	defer transport.CloseIdleConnections()
	response, err := transport.RoundTrip(outbound)
	if err != nil {
		http.Error(writer, "Proxy request failed", http.StatusBadGateway)
		return
	}
	defer response.Body.Close()
	removeHopHeaders(response.Header)
	for name, values := range response.Header {
		for _, value := range values {
			writer.Header().Add(name, value)
		}
	}
	writer.WriteHeader(response.StatusCode)
	buffer := make([]byte, 32*1024)
	for {
		count, readErr := response.Body.Read(buffer)
		if count > 0 {
			if _, err = writer.Write(buffer[:count]); err != nil {
				return
			}
			if flusher, yes := writer.(http.Flusher); yes {
				flusher.Flush()
			}
		}
		if readErr != nil {
			return
		}
	}
}
func (m *manager) test(name, target string) (any, error) {
	parsed, err := url.Parse(target)
	if err != nil || parsed.Scheme != "https" || parsed.Host == "" || parsed.User != nil {
		return nil, errors.New("AGENTGO_PROXY_TEST_URL")
	}
	m.mu.Lock()
	set := m.set
	if set == nil || set.nodes[name] == nil {
		m.mu.Unlock()
		return nil, errors.New("AGENTGO_PROXY_NODE_MISSING")
	}
	proxy := set.nodes[name]
	set.refs.Add(1)
	m.mu.Unlock()
	defer set.refs.Done()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	transport := &http.Transport{Proxy: nil, TLSClientConfig: &tls.Config{RootCAs: ca.GetCertPool(), MinVersion: tls.VersionTLS12}, DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
		return dialNode(ctx, proxy, address, "global", true)
	}}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	request, _ := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	started := time.Now()
	response, err := client.Do(request)
	if err != nil {
		return map[string]any{"ok": false, "delay": -1}, nil
	}
	_ = response.Body.Close()
	delay := time.Since(started).Milliseconds()
	passed := response.StatusCode >= 200 && response.StatusCode < 400
	if passed {
		m.mu.Lock()
		if m.set == set {
			for index := range set.info {
				if set.info[index].Name == name {
					set.info[index].Delay = delay
				}
			}
		}
		m.mu.Unlock()
	}
	return map[string]any{"ok": passed, "delay": delay}, nil
}
func dispatch(operation, first, second string) (result string) {
	defer func() {
		if recover() != nil {
			result = "__ERROR__:AGENTGO_PROXY_CORE_CONFIG"
		}
	}()
	ML.SetLevel(ML.SILENT)
	var value any
	var err error
	switch operation {
	case "normalize":
		normalized, normalizeError := subscription.Normalize(first)
		if normalizeError != nil {
			return "__ERROR__:" + normalizeError.Error()
		}
		return normalized
	case "start":
		value, err = runtimeProxy.start(first)
	case "stop":
		value = runtimeProxy.stop()
	case "status":
		value = runtimeProxy.status()
	case "select":
		value, err = runtimeProxy.selectNode(first)
	case "test":
		value, err = runtimeProxy.test(first, second)
	default:
		err = errors.New("AGENTGO_PROXY_UNKNOWN_ACTION")
	}
	if err != nil {
		return "__ERROR__:" + err.Error()
	}
	encoded, err := json.Marshal(value)
	if err != nil {
		return "__ERROR__:AGENTGO_PROXY_STATUS_ENCODING"
	}
	return string(encoded)
}

//export AgentGoProxyCall
func AgentGoProxyCall(operation, first, second *C.char) *C.char {
	return C.CString(dispatch(C.GoString(operation), C.GoString(first), C.GoString(second)))
}

//export AgentGoProxyFree
func AgentGoProxyFree(result *C.char) { C.free(unsafe.Pointer(result)) }

func main() {}
