package subscription

import (
	"encoding/base64"
	"encoding/json"
	"strings"
	"testing"
)

func ssrLink() string {
	raw := "node.example:443:auth_sha1_v4:aes-128-cfb:tls1.2_ticket_auth:" + base64.RawURLEncoding.EncodeToString([]byte("secret")) + "/?remarks=" + base64.RawURLEncoding.EncodeToString([]byte("日本 SSR"))
	return "ssr://" + base64.RawURLEncoding.EncodeToString([]byte(raw))
}
func TestFormatsPreserveAllNodes(t *testing.T) {
	uri := ssrLink() + "\nss://" + base64.RawStdEncoding.EncodeToString([]byte("aes-128-gcm:secret")) + "@node.example:8443#SS\n"
	for _, text := range []string{uri, "\ufeff" + uri, base64.StdEncoding.EncodeToString([]byte(uri)), base64.RawStdEncoding.EncodeToString([]byte(uri)), base64.URLEncoding.EncodeToString([]byte(uri)), base64.RawURLEncoding.EncodeToString([]byte(uri)), "proxies: [{name: A, type: http, server: example.test, port: '8080'}, {name: B, type: socks5, server: example.test, port: 1080}]", `{"proxies":[{"name":"A","type":"http","server":"example.test","port":8080},{"name":"B","type":"socks5","server":"example.test","port":1080}]}`} {
		result, err := Normalize(text)
		if err != nil {
			t.Fatal(err)
		}
		var document struct {
			Proxies []map[string]any `json:"proxies"`
		}
		if json.Unmarshal([]byte(result), &document) != nil || len(document.Proxies) != 2 {
			t.Fatal("lost nodes")
		}
		if _, ok := document.Proxies[0]["port"].(float64); !ok {
			t.Fatal("port was not normalized")
		}
		again, err := Normalize(result)
		if err != nil || again != result {
			t.Fatal("normalization is not stable")
		}
	}
}
func TestRejectsPartialAndUnsupportedContent(t *testing.T) {
	for _, text := range []string{ssrLink() + "\nunknown://secret", ssrLink() + "\nssr://broken", ssrLink() + "\nnot a node", "<html>login</html>", "eA==", "proxy-providers: {remote: {url: 'https://secret'}}", "proxies: []", "proxies: [{name: A}]\n---\nother: document", "age-encryption.org/v1\nsecret", strings.Repeat("x", MaxBytes+1), strings.Repeat(ssrLink()+"\n", MaxNodes+1)} {
		result, err := Normalize(text)
		if err == nil || result != "" {
			t.Fatal("invalid content accepted")
		}
		if strings.Contains(err.Error(), "secret") {
			t.Fatal("error leaks subscription")
		}
	}
}
func TestCoreURIProtocols(t *testing.T) {
	for _, link := range []string{
		"hysteria://node.example:443?auth=secret#HY", "hy2://secret@node.example:443#HY2",
		"hysteria2://secret@node.example:443#HY2", "hysteria2+realm://secret@node.example:443#HY2", "hy2+realm://secret@node.example:443#HY2",
		"tuic://00000000-0000-4000-8000-000000000001:secret@node.example:443#TUIC",
		"trojan://secret@node.example:443#Trojan", "vless://00000000-0000-4000-8000-000000000001@node.example:443#VLESS",
		"vmess://" + base64.RawStdEncoding.EncodeToString([]byte(`{"v":"2","ps":"VMess","add":"node.example","port":"443","id":"00000000-0000-4000-8000-000000000001","aid":"0","net":"tcp","type":"none","tls":"tls"}`)),
		"socks://user:secret@node.example:1080#SOCKS", "socks5://node.example:1080#SOCKS", "socks5h://node.example:1080#SOCKS", "http://node.example:8080#HTTP", "https://node.example:443#HTTPS", "anytls://secret@node.example:443#AnyTLS", "mierus://user:secret@node.example?port=443&port=8443&protocol=TCP&protocol=UDP#Mieru",
	} {
		if _, err := Normalize(link); err != nil {
			t.Errorf("scheme %s: %v", strings.Split(link, ":")[0], err)
		}
	}
}
