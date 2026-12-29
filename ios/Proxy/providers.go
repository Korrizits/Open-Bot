package main

import (
	"encoding/json"
	"strings"

	"github.com/router-for-me/CLIProxyAPI/v8/sdk/translator"
	"github.com/router-for-me/CLIProxyAPI/v8/sdk/translator/builtin"
)

// A request carries text only. Transport, credentials and destination stay
// with URLSession. Never pass headers, web page actions, account credentials
// or a user-supplied proxy configuration through the translation SDK.
type chatText struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

func providerPayload(op operation) result {
	var source struct {
		Messages []chatText `json:"messages"`
		Stream   bool       `json:"stream"`
	}
	if strings.TrimSpace(op.Model) == "" || len(op.Model) > 1200 ||
		json.Unmarshal(op.Body, &source) != nil || len(source.Messages) < 2 ||
		source.Messages[0].Role != "system" || source.Messages[len(source.Messages)-1].Role != "user" {
		return result{"error": "request"}
	}
	for i, m := range source.Messages {
		if i != 0 && m.Role != "user" && m.Role != "assistant" {
			return result{"error": "request"}
		}
	}
	envelope := result{"model": op.Model, "messages": source.Messages, "stream": source.Stream}
	sourceBody, err := json.Marshal(envelope)
	if err != nil {
		return result{"error": "request"}
	}
	var target translator.Format
	switch op.Op {
	case "gemini":
		target = translator.FormatGemini
	case "claude":
		target = translator.FormatClaude
	case "chat", "ollama":
		target = translator.FormatOpenAI
	case "responses-text":
		converted := translate(operation{Model: op.Model, Body: sourceBody})
		if body, ok := converted["body"].(result); ok {
			body["stream"] = source.Stream
		}
		return converted
	default:
		return result{"error": "operation"}
	}
	raw := builtin.Registry().TranslateRequest(translator.FormatOpenAI, target, op.Model, sourceBody, source.Stream)
	var response map[string]json.RawMessage
	if json.Unmarshal(raw, &response) != nil {
		return result{"error": "conversion"}
	}
	var clean result
	switch target {
	case translator.FormatGemini:
		if len(response["contents"]) == 0 {
			return result{"error": "conversion"}
		}
		clean = result{"contents": response["contents"]}
		if system := response["systemInstruction"]; len(system) > 0 {
			clean["systemInstruction"] = system
		} else if system := response["system_instruction"]; len(system) > 0 {
			clean["systemInstruction"] = system
		} else if source.Messages[0].Content != "" {
			return result{"error": "conversion"}
		}
	case translator.FormatClaude:
		if len(response["messages"]) == 0 {
			return result{"error": "conversion"}
		}
		clean = result{"model": op.Model, "stream": source.Stream, "max_tokens": 4096, "messages": response["messages"]}
		if system := response["system"]; len(system) > 0 {
			clean["system"] = system
		}
	case translator.FormatOpenAI:
		if len(response["messages"]) == 0 {
			return result{"error": "conversion"}
		}
		clean = result{"model": op.Model, "stream": source.Stream, "messages": response["messages"]}
	}
	return result{"body": clean}
}
