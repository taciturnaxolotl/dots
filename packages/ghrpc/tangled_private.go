package main

import (
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"slices"
)

// pocket is tangled's private record store. PDS records are public, so private repos are declared here.
var pocket = service{"https://api.tangled.org", "did:web:tangled.org#tangled_pocket"}

func (s *atSession) createPrivateRepo(knot service, input createRepoInput) error {
	if err := requirePrivateRepos(knot); err != nil {
		return err
	}
	if err := s.requirePocketNameFree(input.rkey()); err != nil {
		return err
	}
	input.Private = true
	repo, err := s.createRepo(knot, input, s.declarePrivately)
	if err != nil {
		return err
	}
	// Best effort: tangled.org renews this read lease itself once the owner signs in.
	_ = s.procedure(knot, "org.tangled.space.refreshLease", repo, nil)
	return nil
}

// requirePrivateRepos matters because an older knot ignores the private flag and creates a public repo.
func requirePrivateRepos(knot service) error {
	var about struct {
		Capabilities []string `json:"capabilities"`
	}
	if err := call(http.MethodGet, knot.url+"/xrpc/org.tangled.knot.describeKnot", "", nil, &about); err != nil {
		return fmt.Errorf("failed to check knot for private repo support: %w", err)
	}
	if !slices.Contains(about.Capabilities, "knot-private-repos") {
		return fmt.Errorf("knot does not support private repos")
	}
	return nil
}

// requirePocketNameFree matters because putRecord silently replaces whatever holds the name.
func (s *atSession) requirePocketNameFree(rkey string) error {
	params := url.Values{"collection": {declarationNSID}, "rkey": {rkey}}
	err := s.query(pocket, "com.bad-example.pocket.getRecord", params, nil)
	switch {
	case err == nil:
		return fmt.Errorf("a private repo named %s already exists", rkey)
	case isMissing(err):
		return nil
	}
	return fmt.Errorf("failed to check for an existing private repo: %w", err)
}

func (s *atSession) declarePrivately(rkey, repoDID string) error {
	err := s.procedure(pocket, "com.bad-example.pocket.putRecord", map[string]any{
		"collection": declarationNSID,
		"rkey":       rkey,
		"record":     newDeclaration(repoDID),
	}, nil)
	if err == nil {
		return nil
	}
	err = fmt.Errorf("failed to write private record to pocket: %w", err)

	// a put that reported failure can still have landed, and would hold the name
	undo := s.procedure(pocket, "com.bad-example.pocket.deleteRecord",
		map[string]string{"collection": declarationNSID, "rkey": rkey}, nil)
	if undo != nil && !isMissing(undo) {
		return fmt.Errorf("%w (and removing it failed: %v)", err, undo)
	}
	return err
}

// isMissing reports whether pocket has no such record; it answers with either code.
func isMissing(err error) bool {
	var e *xrpcError
	return errors.As(err, &e) && (e.Code == "RecordNotFound" || e.Code == "NotFound")
}
