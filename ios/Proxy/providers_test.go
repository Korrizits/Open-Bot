package main

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestNativeProviders(t *testing.T) {
	for _, name := range []string{"responses-text", "gemini", "claude", "chat", "ollama"} {
		t.Run(name, func(t *testing.T) {
			for _, stream := range []bool{true, false} {
				input, _ := json.Marshal(result{"messages": []chatText{{"system", "Answer briefly."}, {"user", "Hello 🌅"}, {"assistant", "Hi!"}, {"user", "Continue."}},
					"model": "untrusted-name", "tools": []string{"untrusted-tool"}, "url": "https://example.org/ignored", "stream": stream})
				data := dispatch(operation{Op: name, Model: "test-model", Body: input})
				body, ok := data["body"].(result)
				if !ok {
					t.Fatalf("conversion failed: %v", data["error"])
				}
				output, err := json.Marshal(body)
				if err != nil {
					t.Fatal(err)
				}
				for _, want := range []string{"Answer briefly.", "Hello 🌅", "Hi!", "Continue."} {
					if !strings.Contains(string(output), want) {
						t.Errorf("lost chat text %q in %s", want, output)
					}
				}
				for _, reject := range []string{"untrusted-name", "untrusted-tool", "example.org", "authorization", "api_key", "metadata", "safetySettings"} {
					if strings.Contains(string(output), reject) {
						t.Errorf("unexpected property %q", reject)
					}
				}
				if name == "gemini" {
					if len(body) != 2 || body["contents"] == nil || body["systemInstruction"] == nil {
						t.Fatalf("bad Gemini body: %s", output)
					}
				} else if body["model"] != "test-model" || body["stream"] != stream {
					t.Fatalf("bad model or streaming: %s", output)
				}
				if name == "claude" && (body["max_tokens"] != 4096 || body["system"] == nil) {
					t.Errorf("bad Claude limit or system: %s", output)
				}
			}
		})
	}
}

func TestProviderRejectsMalformedChat(t *testing.T) {
	for _, body := range []string{`{}`, `{"messages":[{"role":"user","content":"No system"}]}`, `{"messages":[{"role":"system"},{"role":"tool"},{"role":"user"}]}`} {
		if dispatch(operation{Op: "gemini", Model: "test", Body: json.RawMessage(body)})["error"] != "request" {
			t.Fatal("accepted invalid input")
		}
	}
}
