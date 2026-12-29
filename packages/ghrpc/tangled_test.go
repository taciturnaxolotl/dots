package main

import (
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

const testRepoDID = "did:plc:repo"

type request struct {
	host, method string
	aud          string // audience of the token it carried
	body         map[string]any
}

// fakeNetwork stands in for the PLC directory, PDS, knot and pocket. replies
// overrides the default answer for a method.
type fakeNetwork struct {
	replies map[string]string
	seen    []request
}

func (n *fakeNetwork) RoundTrip(req *http.Request) (*http.Response, error) {
	method := req.URL.Path[strings.LastIndex(req.URL.Path, "/")+1:]
	r := request{host: req.URL.Host, method: method, aud: strings.TrimPrefix(req.Header.Get("Authorization"), "Bearer ")}
	if req.Body != nil {
		_ = json.NewDecoder(req.Body).Decode(&r.body)
	}
	n.seen = append(n.seen, r)

	reply, ok := n.replies[method]
	if !ok {
		switch method {
		case "did:plc:owner":
			reply = `{"service":[{"type":"AtprotoPersonalDataServer","serviceEndpoint":"https://pds.test"}]}`
		case "com.atproto.server.createSession":
			reply = `{"did":"did:plc:owner","accessJwt":"session"}`
		case "com.atproto.server.getServiceAuth":
			reply = `{"token":"` + req.URL.Query().Get("aud") + `"}`
		case "org.tangled.knot.describeKnot":
			reply = `{"capabilities":["tangled1.0","knot-private-repos"]}`
		case "com.bad-example.pocket.getRecord":
			reply = `{"error":"RecordNotFound"}`
		case "org.tangled.repo.createRepo":
			reply = `{"did":"` + testRepoDID + `"}`
		default:
			reply = `{}`
		}
	}
	status := http.StatusOK
	if strings.Contains(reply, `"error"`) {
		status = http.StatusBadRequest
	}
	return &http.Response{StatusCode: status, Status: http.StatusText(status), Header: http.Header{},
		Body: io.NopCloser(strings.NewReader(reply)), Request: req}, nil
}

func (n *fakeNetwork) find(method string) *request {
	i := slices.IndexFunc(n.seen, func(r request) bool { return r.method == method })
	if i < 0 {
		return nil
	}
	return &n.seen[i]
}

func createOn(t *testing.T, private bool, replies map[string]string) (*fakeNetwork, error) {
	t.Helper()
	creds := filepath.Join(t.TempDir(), "creds")
	if err := os.WriteFile(creds, []byte("ACCOUNT1=me\nACCOUNT1_PASSWORD=pw\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	network := &fakeNetwork{replies: replies}
	previous := httpClient
	httpClient = &http.Client{Transport: network}
	t.Cleanup(func() { httpClient = previous })
	cfg := config{plcID: "did:plc:owner", knotHost: "knot.test", branch: "main", credentialsFile: creds}
	return network, createTangledRepo(cfg, "Secret", "", private)
}

func TestPrivateRepoStaysOffThePDS(t *testing.T) {
	network, err := createOn(t, true, nil)
	if err != nil {
		t.Fatal(err)
	}
	if created := network.find("org.tangled.repo.createRepo"); created == nil || created.body["private"] != true {
		t.Fatalf("createRepo did not ask for a private repo: %+v", created)
	}
	if network.find("com.atproto.repo.createRecord") != nil {
		t.Fatal("a private repo was declared in the public PDS")
	}
	put := network.find("com.bad-example.pocket.putRecord")
	if put == nil {
		t.Fatal("the repo was not declared in pocket")
	}
	if put.host != "api.tangled.org" || put.aud != pocket.audience {
		t.Errorf("pocket write went to %s for %q", put.host, put.aud)
	}
	if put.body["rkey"] != "secret" || put.body["record"].(map[string]any)["repo"] != testRepoDID {
		t.Errorf("wrong declaration: %+v", put.body)
	}
	if lease := network.find("org.tangled.space.refreshLease"); lease == nil || lease.body["repo"] != testRepoDID {
		t.Errorf("no read lease was granted: %+v", lease)
	}
}

func TestPublicRepoIsDeclaredOnThePDS(t *testing.T) {
	network, err := createOn(t, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	if network.find("com.atproto.repo.createRecord") == nil {
		t.Error("a public repo was not declared in the PDS")
	}
	if _, sent := network.find("org.tangled.repo.createRepo").body["private"]; sent {
		t.Error("a public repo was created with the private flag")
	}
	for _, r := range network.seen {
		if strings.Contains(r.method, "pocket") {
			t.Errorf("a public repo touched pocket: %s", r.method)
		}
	}
}

func TestPrivateRepoRefusals(t *testing.T) {
	for name, replies := range map[string]map[string]string{
		"knot without support": {"org.tangled.knot.describeKnot": `{"capabilities":["tangled1.0"]}`},
		"name already private": {"com.bad-example.pocket.getRecord": `{"value":{"repo":"did:plc:other"}}`},
		"pocket unavailable":   {"com.bad-example.pocket.getRecord": `{"error":"InternalServerError"}`},
	} {
		t.Run(name, func(t *testing.T) {
			network, err := createOn(t, true, replies)
			if err == nil {
				t.Fatal("expected an error")
			}
			if network.find("org.tangled.repo.createRepo") != nil {
				t.Fatal("the repo was created anyway")
			}
		})
	}
}

func TestFailedPrivateDeclarationRollsBack(t *testing.T) {
	network, err := createOn(t, true, map[string]string{"com.bad-example.pocket.putRecord": `{"error":"InternalServerError"}`})
	if err == nil {
		t.Fatal("expected an error")
	}
	if network.find("com.bad-example.pocket.deleteRecord") == nil {
		t.Error("the pocket declaration was not cleaned up")
	}
	if deleted := network.find("org.tangled.repo.deleteRepo"); deleted == nil || deleted.body["repo"] != testRepoDID {
		t.Errorf("the knot repo was not deleted: %+v", deleted)
	}
}
