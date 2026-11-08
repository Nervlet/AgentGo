// Copied into cmd/agentgo-subscription in the pinned Mihomo source module.
package main

import (
	"fmt"
	subscription "github.com/metacubex/mihomo/component/agentgosubscription"
	"io"
	"os"
)

func main() {
	data, err := io.ReadAll(io.LimitReader(os.Stdin, subscription.MaxBytes+1))
	if err != nil {
		fmt.Fprint(os.Stderr, "AGENTGO_PROXY_CONFIG_CONTENT")
		os.Exit(1)
	}
	result, err := subscription.Normalize(string(data))
	if err != nil {
		fmt.Fprint(os.Stderr, err.Error())
		os.Exit(1)
	}
	fmt.Fprint(os.Stdout, result)
}
