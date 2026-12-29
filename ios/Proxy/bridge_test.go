package main

import (
	"crypto/rand"
	"crypto/rsa"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/google/uuid"
	"golang.org/x/oauth2"
)

func TestConversion(t *testing.T) {
	op := operation{Op: "responses", Model: "gpt-test", Body: json.RawMessage(`{"model":"gpt-test","messages":[{"role":"system","content":"Be brief."},{"role":"user","content":"Hello"},{"role":"assistant","content":"Hi!"},{"role":"user","content":"Hello again"}],"tools":[{"type":"web_search"}],"stream":false,"store":true}`)}
	reply := dispatch(op)
	body, ok := reply["body"].(result)
	if !ok || body["stream"] != true || body["store"] != false || body["model"] != "gpt-test" || len(body) != 5 {
		t.Fatal("Unexpected outbound envelope")
	}
	items := body["input"].([]json.RawMessage)
	if len(items) != 4 {
		t.Fatal("Missing messages")
	}
	for index, role := range []string{"developer", "user", "assistant", "user"} {
		var item struct{ Role string }
		if json.Unmarshal(items[index], &item) != nil || item.Role != role {
			t.Fatal("Role lost")
		}
	}
	op.Body = json.RawMessage(`{"messages":[]}`)
	if dispatch(op)["error"] == nil {
		t.Fatal("Empty input accepted")
	}
}

func newLogin(t *testing.T, client string) (string, *url.URL) {
	t.Helper()
	host := uuid.New()
	data := dispatch(operation{Op: "begin", Host: host.String(), Client: client})
	if data["error"] != nil {
		t.Fatal("Couldn’t start callback")
	}
	id := data["handle"].(string)
	t.Cleanup(func() { cancelLogin(id) })
	u, err := url.Parse(data["url"].(string))
	if err != nil || u.Scheme != "https" || u.Host != "auth.openai.com" || u.Path != "/api/accounts/authorize" {
		t.Fatal("Unexpected issuer")
	}
	q := u.Query()
	if q.Get("ext_agent_host_id") != host.URN() || q.Get("scope") != scope || q.Get("resource") != resource || q.Get("code_challenge_method") != "S256" || len(q.Get("nonce")) < 40 || len(q.Get("state")) < 40 {
		t.Fatal("Invalid authorization parameters")
	}
	if (client == "") != (q.Get("agent_name_hint") == "Open Bot") {
		t.Fatal("Agent hint on wrong flow")
	}
	callback, err := url.Parse(q.Get("redirect_uri"))
	if err != nil || callback.Hostname() != "127.0.0.1" || callback.Scheme != "http" || callback.Path != callbackPath || callback.Port() == "" {
		t.Fatal("Wrong listener")
	}
	return id, u
}

func visit(t *testing.T, url string, want int) {
	t.Helper()
	client := http.Client{Timeout: 2 * time.Second}
	res, err := client.Get(url)
	if err != nil {
		t.Fatal("Local callback unavailable")
	}
	defer res.Body.Close()
	body, _ := io.ReadAll(res.Body)
	if res.StatusCode != want || res.Header.Get("Cache-Control") != "no-store" || strings.Contains(string(body), "fixture") {
		t.Fatal("Invalid callback response")
	}
}

func TestOpenRouterCallback(t *testing.T) {
	if dispatch(operation{Op: "openrouter-login", Client: "openai"})["error"] != "registration" {
		t.Fatal("A user-controlled client must not affect the provider")
	}
	entry := dispatch(operation{Op: "openrouter-login"})
	id := entry["handle"].(string)
	defer cancelLogin(id)
	u, err := url.Parse(entry["url"].(string))
	if err != nil || u.Scheme != "https" || u.Host != "openrouter.ai" || u.Path != "/auth" {
		t.Fatal("Wrong provider host")
	}
	q := u.Query()
	callback, err := url.Parse(q.Get("callback_url"))
	if err != nil || callback.Scheme != "http" || callback.Hostname() != "localhost" || callback.Port() == "" ||
		callback.Path != callbackPath || q.Get("code_challenge_method") != "S256" || q.Get("key_label") == "" ||
		len(q.Get("state")) < 40 || len(q) != 5 {
		t.Fatal("Wrong local sign-in parameters")
	}
	visit(t, callback.String()+"?state=wrong&code=fixture", 400)
	query := "?state=" + url.QueryEscape(q.Get("state")) + "&code=fixture"
	visit(t, callback.String()+query+"&client_id=unrelated", 400)
	visit(t, callback.String()+query+"&code=second", 400)
	visit(t, strings.Replace(callback.String(), "localhost", "127.0.0.1", 1)+query, 400)
	if pollLogin(id)["waiting"] != true {
		t.Fatal("Unexpected sign-in consumed")
	}
	visit(t, callback.String()+query, 200)
	proof := pollLogin(id)
	if proof["client"] != "openrouter" || proof["code"] != "fixture" || proof["redirect"] != callback.String() ||
		oauth2.S256ChallengeFromVerifier(proof["verifier"].(string)) != q.Get("code_challenge") {
		t.Fatal("Wrong exchange proof")
	}
	if pollLogin(id)["error"] != "expired" {
		t.Fatal("Code cannot be reused")
	}
}

func TestRegistration(t *testing.T) {
	id, u := newLogin(t, "")
	q := u.Query()
	if q.Get("client_id") != registration {
		t.Fatal("Not registering a new account")
	}
	endpoint := q.Get("redirect_uri")
	visit(t, endpoint+"?state=wrong&code=fixture", 400)
	request := endpoint + "?state=" + q.Get("state") + "&code=fixture"
	visit(t, request, 400)
	visit(t, request+"&client_id=oaiapp_example&code=fixture", 400)
	if pollLogin(id)["waiting"] != true {
		t.Fatal("Unrelated callbacks consumed pending login")
	}
	visit(t, request+"&client_id=oaiapp_example", 200)
	reply := pollLogin(id)
	if reply["code"] != "fixture" || reply["client"] != "oaiapp_example" || reply["nonce"] != q.Get("nonce") || reply["redirect"] != endpoint ||
		oauth2.S256ChallengeFromVerifier(reply["verifier"].(string)) != q.Get("code_challenge") {
		t.Fatal("Pending attempt did not match callback")
	}
	if pollLogin(id)["error"] != "expired" {
		t.Fatal("Reused callback")
	}
}

func TestReturningUserAndCancellation(t *testing.T) {
	id, u := newLogin(t, "oaiapp_returning")
	q := u.Query()
	if q.Get("client_id") != "oaiapp_returning" || q.Has("agent_name_hint") {
		t.Fatal("Did not reuse registration")
	}
	endpoint := q.Get("redirect_uri") + "?state=" + q.Get("state")
	visit(t, endpoint+"&code=fixture&client_id=oaiapp_other", 400)
	visit(t, endpoint+"&code=fixture", 200)
	if pollLogin(id)["client"] != "oaiapp_returning" {
		t.Fatal("Registration changed")
	}
	id, u = newLogin(t, "")
	visit(t, u.Query().Get("redirect_uri")+"?state="+u.Query().Get("state")+"&error=access_denied&code=fixture", 200)
	if pollLogin(id)["error"] != "denied" {
		t.Fatal("Ignored consent refusal")
	}
	id, u = newLogin(t, "")
	if startLogin(operation{Host: uuid.NewString()})["error"] != "busy" {
		t.Fatal("Parallel sign-ins accepted")
	}
	cancelLogin(id)
	if pollLogin(id)["error"] != "expired" {
		t.Fatal("Disposed login available")
	}
	addr, _ := url.Parse(u.Query().Get("redirect_uri"))
	if c, err := net.DialTimeout("tcp", addr.Host, time.Second); err == nil {
		c.Close()
		t.Fatal("Listener stayed open")
	}
}

func TestVerifiedProfile(t *testing.T) {
	private, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.RS256, Key: private}, nil)
	if err != nil {
		t.Fatal(err)
	}
	keys, err := json.Marshal(jose.JSONWebKeySet{Keys: []jose.JSONWebKey{{Key: &private.PublicKey, Use: "sig", Algorithm: "RS256"}}})
	if err != nil {
		t.Fatal(err)
	}
	makeIdentity := func(exp time.Time) string {
		b, _ := json.Marshal(result{"iss": issuer, "aud": "oaiapp_fixture", "nonce": "fresh", "sub": "test-account", "exp": exp.Unix(), "iat": time.Now().Unix(), "email": "test@example.org"})
		token, err := signer.Sign(b)
		if err != nil {
			t.Fatal(err)
		}
		s, err := token.CompactSerialize()
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	op := operation{Op: "verify", Identity: makeIdentity(time.Now().Add(time.Minute)), Client: "oaiapp_fixture", Keys: keys, Nonce: "fresh", Access: "test"}
	if dispatch(op)["subject"] != "test-account" {
		t.Fatal("Good identity rejected")
	}
	for _, change := range []func(*operation){
		func(v *operation) { v.Client = "oaiapp_other" },
		func(v *operation) { v.Nonce = "stale" },
		func(v *operation) { v.Keys = nil },
		func(v *operation) { v.Identity = makeIdentity(time.Now().Add(-time.Minute)) },
	} {
		v := op
		change(&v)
		if dispatch(v)["error"] != "identity" {
			t.Fatal("Invalid profile accepted")
		}
	}
}
