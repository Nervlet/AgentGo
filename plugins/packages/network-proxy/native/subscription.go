// Shared subscription decoding for the phone bridge and the remote helper.
// Parsing never downloads providers, loads files, or applies subscription rules.
package subscription

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/url"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/metacubex/mihomo/common/convert"
	ML "github.com/metacubex/mihomo/log"
	"go.yaml.in/yaml/v3"
)

const MaxBytes = 512 * 1024
const MaxNodes = 1000

// Normalize retains node data only. Consumers still validate fields and construct
// adapters before replacing the working configuration.
func Normalize(content string) (result string, err error) {
	defer func() {
		if recover() != nil {
			result = ""
			err = errors.New("AGENTGO_PROXY_NODE_PARAMETERS")
		}
	}()
	if len(content) == 0 || len(content) > MaxBytes || !utf8.ValidString(content) {
		return "", errors.New("AGENTGO_PROXY_CONFIG_CONTENT")
	}
	text := strings.TrimSpace(strings.TrimPrefix(content, "\ufeff"))
	if strings.HasPrefix(text, "age-encryption.org/") || strings.HasPrefix(text, "-----BEGIN AGE ENCRYPTED FILE-----") {
		return "", errors.New("AGENTGO_PROXY_SUBSCRIPTION_ENCRYPTED")
	}
	var document struct {
		Proxies []map[string]any `yaml:"proxies"`
	}
	var root yaml.Node
	if yaml.Unmarshal([]byte(text), &root) == nil && len(root.Content) == 1 && root.Content[0].Kind == yaml.MappingNode {
		// Reject additional YAML documents rather than accepting only the first.
		decoder := yaml.NewDecoder(strings.NewReader(text))
		if decoder.Decode(&document) != nil {
			return "", errors.New("AGENTGO_PROXY_NODE_PARAMETERS")
		}
		var extra any
		if decoder.Decode(&extra) != io.EOF {
			return "", errors.New("AGENTGO_PROXY_NODE_PARAMETERS")
		}
		if len(document.Proxies) == 0 {
			return "", errors.New("AGENTGO_PROXY_SUBSCRIPTION_FORMAT")
		}
	} else {
		data := []byte(text)
		if !strings.Contains(text, "://") {
			compact := strings.Join(strings.Fields(text), "")
			decoded := false
			for _, encoding := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding} {
				if value, decodeError := encoding.Strict().DecodeString(compact); decodeError == nil {
					data = value
					decoded = true
					break
				}
			}
			if !decoded {
				return "", errors.New("AGENTGO_PROXY_SUBSCRIPTION_FORMAT")
			}
		}
		if len(data) > MaxBytes || !utf8.Valid(data) {
			return "", errors.New("AGENTGO_PROXY_CONFIG_CONTENT")
		}
		lines := make([]string, 0)
		for _, line := range strings.Split(string(data), "\n") {
			line = strings.TrimSpace(line)
			if line == "" {
				continue
			}
			if !strings.Contains(line, "://") {
				return "", errors.New("AGENTGO_PROXY_SUBSCRIPTION_FORMAT")
			}
			lines = append(lines, line)
			if len(lines) > MaxNodes {
				return "", errors.New("AGENTGO_PROXY_NODE_COUNT")
			}
		}
		// The upstream converter normally skips unrecognized or malformed entries.
		// Require every input entry to survive conversion; never silently drop nodes.
		ML.SetLevel(ML.SILENT)
		expected := 0
		for _, line := range lines {
			converted, lineError := convert.ConvertsV2Ray([]byte(line))
			wanted := 1
			if strings.HasPrefix(strings.ToLower(line), "mierus://") {
				address, parseError := url.Parse(line)
				if parseError != nil {
					return "", errors.New("AGENTGO_PROXY_SUBSCRIPTION_FORMAT")
				}
				wanted = len(address.Query()["port"])
			}
			if lineError != nil || wanted == 0 || len(converted) != wanted {
				return "", errors.New("AGENTGO_PROXY_SUBSCRIPTION_FORMAT")
			}
			expected += wanted
			if expected > MaxNodes {
				return "", errors.New("AGENTGO_PROXY_NODE_COUNT")
			}
		}
		nodes, convertError := convert.ConvertsV2Ray([]byte(strings.Join(lines, "\n")))
		if convertError != nil || len(nodes) != expected {
			return "", errors.New("AGENTGO_PROXY_SUBSCRIPTION_FORMAT")
		}
		document.Proxies = nodes
	}
	if len(document.Proxies) == 0 || len(document.Proxies) > MaxNodes {
		return "", errors.New("AGENTGO_PROXY_NODE_COUNT")
	}
	for _, node := range document.Proxies {
		// Mihomo accepts ports encoded as strings; its URI converter emits them too.
		if port, ok := node["port"].(string); ok {
			value, parseError := strconv.Atoi(port)
			if parseError != nil {
				return "", errors.New("AGENTGO_PROXY_NODE_ADDRESS")
			}
			node["port"] = value
		}
	}
	// JSON is also valid YAML and avoids YAML tags/aliases in the saved format.
	encoded, encodeError := json.Marshal(struct {
		Proxies []map[string]any `json:"proxies"`
	}{document.Proxies})
	if encodeError != nil {
		return "", errors.New("AGENTGO_PROXY_NODE_PARAMETERS")
	}
	if len(encoded) > MaxBytes {
		return "", errors.New("AGENTGO_PROXY_CONFIG_CONTENT")
	}
	if bytes.Contains(encoded, []byte("\\u0000")) {
		return "", errors.New("AGENTGO_PROXY_NODE_PARAMETERS")
	}
	return string(encoded), nil
}
