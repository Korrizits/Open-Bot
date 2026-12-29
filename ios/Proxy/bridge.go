// Open Bot uses CLIProxyAPI's translation SDK inside the app process. The
// library does not start the proxy daemon, load its configuration, or expose
// an inference port. Only interactive sign-in starts a loopback callback.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"strings"
	"unsafe"

	"github.com/router-for-me/CLIProxyAPI/v8/sdk/translator"
	"github.com/router-for-me/CLIProxyAPI/v8/sdk/translator/builtin"
	"github.com/sirupsen/logrus"
)

type operation struct {
	Op, Model, Host, Client, Handle, Nonce, Identity, Access string
	Body, Keys                                               json.RawMessage
}

type result map[string]any

var registry = builtin.NewResponsesRegistry()

func init() {
	// This process handles private messages. Upstream diagnostics must
	// never log a request body to the device console.
	logrus.SetLevel(logrus.PanicLevel)
}

func translate(op operation) result {
	if strings.TrimSpace(op.Model) == "" || len(op.Model) > 1200 || !json.Valid(op.Body) {
		return result{"error": "request"}
	}
	data := registry.TranslateRequest(translator.FormatOpenAI, translator.FormatOpenAIResponse,
		op.Model, op.Body, true)
	// Pin a text-only Responses request. No endpoint or tool definition from
	// the source envelope can make its way into the provider request.
	var converted struct {
		Model        string
		Input        []json.RawMessage
		Instructions string
	}
	if json.Unmarshal(data, &converted) != nil || converted.Model != op.Model || len(converted.Input) == 0 {
		return result{"error": "conversion"}
	}
	return result{"body": result{"model": op.Model, "input": converted.Input,
		"instructions": converted.Instructions, "store": false, "stream": true}}
}

func dispatch(op operation) result {
	switch op.Op {
	case "responses":
		return translate(op)
	case "gemini", "claude", "responses-text", "chat", "ollama":
		return providerPayload(op)
	case "begin", "openrouter-login":
		return startLogin(op)
	case "poll":
		return pollLogin(op.Handle)
	case "cancel":
		return cancelLogin(op.Handle)
	case "verify":
		return verifyIdentity(op)
	}
	return result{"error": "operation"}
}

//export OpenBotProxyCall
func OpenBotProxyCall(data unsafe.Pointer, count C.int) (output *C.char) {
	defer func() {
		if recover() != nil {
			output = C.CString(`{"error":"internal"}`)
		}
	}()
	var op operation
	if data == nil || count <= 0 || count > 4*1024*1024 || json.Unmarshal(C.GoBytes(data, count), &op) != nil {
		return C.CString(`{"error":"input"}`)
	}
	response, err := json.Marshal(dispatch(op))
	if err != nil {
		return C.CString(`{"error":"encoding"}`)
	}
	return C.CString(string(response))
}

func main() {}
