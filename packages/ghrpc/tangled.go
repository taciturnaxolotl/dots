package main

import (
	"fmt"
	"net/http"
	"strings"
	"time"
)

type createRepoInput struct {
	Name          string `json:"name"`
	DefaultBranch string `json:"defaultBranch"`
	Description   string `json:"description,omitempty"`
	Private       bool   `json:"private,omitempty"`
}

// rkey matches the record key the knot derives from the name.
func (in createRepoInput) rkey() string { return strings.ToLower(in.Name) }

type repoRef struct {
	Repo string `json:"repo"`
}

const declarationNSID = "org.tangled.repo.declaration"

// declaration is the record that makes tangled.org list a knot's repo under its owner.
type declaration struct {
	Type      string `json:"$type"`
	Repo      string `json:"repo"`
	CreatedAt string `json:"createdAt"`
}

func newDeclaration(repoDID string) declaration {
	return declaration{declarationNSID, repoDID, time.Now().UTC().Format(time.RFC3339)}
}

// maxDescriptionRunes matches the cap tangled's own migrator applies.
const maxDescriptionRunes = 140

func createTangledRepo(cfg config, name, description string, private bool) error {
	session, err := login(cfg)
	if err != nil {
		return err
	}
	knot := service{"https://" + cfg.knotHost, "did:web:" + cfg.knotHost}
	input := createRepoInput{Name: name, DefaultBranch: cfg.branch}
	if runes := []rune(strings.TrimSpace(description)); len(runes) > 0 {
		input.Description = string(runes[:min(len(runes), maxDescriptionRunes)])
	}
	if private {
		return session.createPrivateRepo(knot, input)
	}
	_, err = session.createRepo(knot, input, session.declarePublicly)
	return err
}

// createRepo creates the repo on the knot and declares it, undoing the first if the second fails.
func (s *atSession) createRepo(knot service, input createRepoInput, declare func(rkey, repoDID string) error) (repoRef, error) {
	var created struct {
		DID string `json:"did"`
	}
	if err := s.procedure(knot, "org.tangled.repo.createRepo", input, &created); err != nil {
		return repoRef{}, fmt.Errorf("failed to create repo on knot: %w", err)
	}
	if created.DID == "" {
		return repoRef{}, fmt.Errorf("knot returned no repo did")
	}

	repo := repoRef{created.DID}
	if err := declare(input.rkey(), created.DID); err != nil {
		// an undeclared knot repo would make every retry fail with a name conflict
		if undo := s.procedure(knot, "org.tangled.repo.deleteRepo", repo, nil); undo != nil {
			return repoRef{}, fmt.Errorf("%w (and rolling back %s failed: %v)", err, created.DID, undo)
		}
		return repoRef{}, err
	}
	return repo, nil
}

func (s *atSession) declarePublicly(rkey, repoDID string) error {
	err := call(http.MethodPost, s.pds+"/xrpc/com.atproto.repo.createRecord", s.AccessJwt, map[string]any{
		"repo":       s.DID,
		"collection": declarationNSID,
		"rkey":       rkey,
		"record":     newDeclaration(repoDID),
	}, nil)
	if err != nil {
		return fmt.Errorf("failed to write record to PDS: %w", err)
	}
	return nil
}
