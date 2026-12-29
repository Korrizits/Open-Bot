package main

import (
	"context"
	"crypto/rsa"
	"encoding/json"
	"strings"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
	"github.com/go-jose/go-jose/v4"
)

const issuer = "https://auth.openai.com"
const resource = "https://api.openai.com/v1"
const registration = "dynamic_agent_client"

// The app passes keys fetched directly from OpenAI's published JWKS URI.
// No location, signing algorithm or public key supplied by a token is used.
func verifyIdentity(op operation) result {
	failed := result{"error": "identity"}
	if !validClient(op.Client) || op.Identity == "" || op.Access == "" || op.Nonce == "" {
		return failed
	}
	var jwks jose.JSONWebKeySet
	if json.Unmarshal(op.Keys, &jwks) != nil || len(jwks.Keys) > 64 {
		return failed
	}
	keys := &oidc.StaticKeySet{}
	for _, k := range jwks.Keys {
		pub, ok := k.Key.(*rsa.PublicKey)
		if ok && (k.Use == "sig" || k.Use == "") && (k.Algorithm == "RS256" || k.Algorithm == "") &&
			pub.Size() >= 256 && pub.Size() <= 1024 {
			keys.PublicKeys = append(keys.PublicKeys, pub)
		}
	}
	if len(keys.PublicKeys) == 0 {
		return failed
	}
	verifier := oidc.NewVerifier(issuer, keys, &oidc.Config{ClientID: op.Client, SupportedSigningAlgs: []string{"RS256"}})
	token, err := verifier.Verify(context.Background(), op.Identity)
	if err != nil || token.Issuer != issuer || token.Nonce != op.Nonce || strings.TrimSpace(token.Subject) == "" ||
		token.IssuedAt.After(time.Now().Add(time.Minute)) {
		return failed
	}
	var profile struct {
		Email string
		AZP   string
	}
	if token.Claims(&profile) != nil || ((profile.AZP != "" || len(token.Audience) > 1) && profile.AZP != op.Client) {
		return failed
	}
	if token.AccessTokenHash != "" && token.VerifyAccessToken(op.Access) != nil {
		return failed
	}
	return result{"subject": token.Subject, "email": profile.Email}
}
