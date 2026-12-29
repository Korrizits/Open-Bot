package main

import (
	"crypto/rand"
	"encoding/base64"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"golang.org/x/oauth2"
)

const callbackPath = "/auth/callback"
const scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

type attempt struct {
	listener                                 net.Listener
	state, nonce, verifier, redirect, client string
	host                                     string
	response                                 chan result
	expire                                   *time.Timer
	once                                     sync.Once
}

var logins = struct {
	sync.Mutex
	entries map[string]*attempt
}{entries: make(map[string]*attempt)}

func token() string {
	bytes := make([]byte, 32)
	rand.Read(bytes)
	return base64.RawURLEncoding.EncodeToString(bytes)
}

func validClient(c string) bool {
	if len(c) < 4 || len(c) > 512 || c == registration {
		return false
	}
	for _, r := range c {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' ||
			r == '_' || r == '-' || r == '.') {
			return false
		}
	}
	return true
}

func startLogin(op operation) result {
	viaRouter := op.Op == "openrouter-login"
	host, err := uuid.Parse(op.Host)
	if viaRouter && (op.Host != "" || op.Client != "") {
		return result{"error": "registration"}
	}
	if !viaRouter && (err != nil || host.Version() != 4 || host.Variant() != uuid.RFC4122 || (op.Client != "" && !validClient(op.Client))) {
		return result{"error": "registration"}
	}
	logins.Lock()
	defer logins.Unlock()
	if len(logins.entries) != 0 {
		return result{"error": "busy"}
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return result{"error": "listener"}
	}
	id := token()
	a := &attempt{
		listener: listener, state: token(), nonce: token(), verifier: oauth2.GenerateVerifier(),
		redirect: "http://" + listener.Addr().String() + callbackPath, client: op.Client,
		host:     listener.Addr().String(),
		response: make(chan result, 1),
	}
	var authURL string
	if viaRouter {
		// OpenRouter grants a scoped user-controlled key. No OpenAI client
		// identifier, agent registration or account data crosses this route.
		_, port, _ := net.SplitHostPort(a.host)
		a.host = net.JoinHostPort("localhost", port)
		a.redirect = "http://" + a.host + callbackPath
		a.client = "openrouter"
		parameters := url.Values{
			"callback_url": {a.redirect}, "code_challenge": {oauth2.S256ChallengeFromVerifier(a.verifier)},
			"code_challenge_method": {"S256"}, "key_label": {"Open Bot on iPhone"}, "state": {a.state},
		}
		authURL = "https://openrouter.ai/auth?" + parameters.Encode()
	} else {
		client := op.Client
		if client == "" {
			client = registration
		}
		config := oauth2.Config{Endpoint: oauth2.Endpoint{AuthURL: issuer + "/api/accounts/authorize"},
			ClientID: client, RedirectURL: a.redirect, Scopes: strings.Fields(scope)}
		authURL = config.AuthCodeURL(a.state, oauth2.S256ChallengeOption(a.verifier),
			oauth2.SetAuthURLParam("ext_agent_host_id", host.URN()),
			oauth2.SetAuthURLParam("resource", resource), oauth2.SetAuthURLParam("nonce", a.nonce))
		if op.Client == "" {
			authURL += "&agent_name_hint=" + url.QueryEscape("Open Bot")
		}
	}
	logins.entries[id] = a
	a.expire = time.AfterFunc(5*time.Minute, func() { cancelLogin(id) })
	server := &http.Server{Handler: a, ReadHeaderTimeout: 4 * time.Second, ReadTimeout: 5 * time.Second,
		WriteTimeout: 5 * time.Second, IdleTimeout: 3 * time.Second, MaxHeaderBytes: 24 * 1024}
	server.SetKeepAlivesEnabled(false)
	go func() { _ = server.Serve(listener) }()
	return result{"handle": id, "url": authURL}
}

func (a *attempt) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("Content-Security-Policy", "default-src 'none'")
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	bad := func() { http.Error(w, "Invalid sign-in callback.", http.StatusBadRequest) }
	if r.Method != http.MethodGet || r.Host != a.host ||
		r.URL.IsAbs() || r.URL.EscapedPath() != callbackPath || len(r.URL.RawQuery) > 16384 ||
		r.ContentLength != 0 {
		bad()
		return
	}
	q, err := url.ParseQuery(r.URL.RawQuery)
	if err != nil || q.Get("state") != a.state {
		bad()
		return
	}
	for _, items := range q {
		if len(items) != 1 {
			bad()
			return
		}
	}
	var reply result
	if q.Has("error") {
		reply = result{"error": "denied"}
	} else {
		client := q.Get("client_id")
		if client == "" {
			client = a.client
		}
		if !validClient(client) || (a.client != "" && client != a.client) || q.Get("code") == "" ||
			len(q.Get("code")) > 8192 {
			bad()
			return
		}
		reply = result{"client": client, "code": q.Get("code"), "verifier": a.verifier, "nonce": a.nonce, "redirect": a.redirect}
	}
	won := false
	a.once.Do(func() {
		a.response <- reply
		won = true
		_ = a.listener.Close()
	})
	if !won {
		bad()
		return
	}
	_, _ = w.Write([]byte("Return to Open Bot to finish signing in."))
}

func pollLogin(handle string) result {
	logins.Lock()
	defer logins.Unlock()
	a := logins.entries[handle]
	if a == nil {
		return result{"error": "expired"}
	}
	select {
	case value := <-a.response:
		delete(logins.entries, handle)
		a.expire.Stop()
		return value
	default:
		return result{"waiting": true}
	}
}

func cancelLogin(handle string) result {
	logins.Lock()
	defer logins.Unlock()
	a := logins.entries[handle]
	if a != nil {
		delete(logins.entries, handle)
		a.expire.Stop()
		_ = a.listener.Close()
	}
	return result{"closed": true}
}
