package plan

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"

	"github.com/0mega24/bedrock/tool"
)

// Files of quarry in the work folder (the core has main.tf.json, the plan and its hash): moves.json
// is what quarry move does.
const (
	movesFile = "moves.json"

	// fillFile holds the import noise that apply writes into the state (importFills).
	fillFile = "fill.json"

	// refreshFile is a refresh-only plan, kept only while quarry plan looks for moves.
	refreshFile = "refresh.bin"
)

// HoldImportNoise plans again when the saved plan imports guests and also writes bpg's defaults
// into them (importFills), with those attributes held, so the apply only imports. It saves the
// values for FillState and returns the config of the new plan.
func HoldImportNoise(ctx context.Context, w *tool.Work, config []byte) ([]byte, error) {
	changes, err := importChanges(ctx, w)
	if err != nil {
		return nil, err
	}
	fills := importFills(changes)
	if len(fills) == 0 {
		return config, nil
	}
	held, err := holdImports(config, fills)
	if err != nil {
		return nil, err
	}
	raw, err := json.Marshal(fills)
	if err != nil {
		return nil, err
	}
	if err := os.WriteFile(w.Path(tool.ConfigFile), held, 0o644); err != nil {
		return nil, fmt.Errorf("write %s: %w", tool.ConfigFile, err)
	}
	if err := os.WriteFile(w.Path(fillFile), raw, 0o644); err != nil {
		return nil, fmt.Errorf("write %s: %w", fillFile, err)
	}
	fmt.Fprintln(w.Stdout, "\nquarry: the import also writes bpg's defaults, and bpg restarts a guest for that; "+
		"planning again with them held (quarry writes them into the state after the apply)")
	if _, err := w.TofuPlan(ctx); err != nil {
		return nil, err
	}
	if changes, err = importChanges(ctx, w); err != nil {
		return nil, err
	}
	if names := importUpdates(changes); len(names) > 0 {
		return nil, fmt.Errorf("refusing an import that still changes the guest: %s", strings.Join(names, " "))
	}
	return held, nil
}

// importChanges reads the resource changes of the saved plan.
func importChanges(ctx context.Context, w *tool.Work) ([]tool.ImportChange, error) {
	shown, err := w.Output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json", tool.PlanFile)
	if err != nil {
		return nil, err
	}
	var saved struct {
		ResourceChanges []tool.ImportChange `json:"resource_changes"`
	}
	if err := json.Unmarshal([]byte(shown), &saved); err != nil {
		return nil, fmt.Errorf("read the saved plan: %w", err)
	}
	return saved.ResourceChanges, nil
}

// FillState writes the import noise that the plan held (fillFile) into the state.
func FillState(ctx context.Context, w *tool.Work) error {
	raw, err := os.ReadFile(w.Path(fillFile))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("read %s: %w", fillFile, err)
	}
	var fills map[string]map[string]json.RawMessage
	if err := json.Unmarshal(raw, &fills); err != nil {
		return fmt.Errorf("read %s: %w", fillFile, err)
	}
	pulled, err := w.Output(ctx, "tofu", "-chdir="+w.Dir, "state", "pull")
	if err != nil {
		return err
	}
	filled, hit, err := fillAttributes([]byte(pulled), fills)
	if err != nil {
		return err
	}
	if hit {
		if err := w.PushState(ctx, "filled.tfstate", filled); err != nil {
			return fmt.Errorf("%w; do not apply a plan that updates the imported guests: bpg would restart them", err)
		}
		// A state that OpenTofu cannot read stops every later plan: put the pulled one back.
		if _, err := w.Output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json"); err != nil {
			if perr := w.PushState(ctx, "pulled.tfstate", []byte(pulled), "-force"); perr != nil {
				return fmt.Errorf("the filled state does not read (%w), and putting the pulled state back failed: %w", err, perr)
			}
			return fmt.Errorf("the filled state does not read (%w); the state before the fill is back, and %s stays", err, fillFile)
		}
	}
	return os.Remove(w.Path(fillFile))
}

// checkAdoptions stops the plan when an adopted guest that is not in the state yet does not exist
// as the data says: OpenTofu would fail on the import with a less clear error.
func checkAdoptions(ctx context.Context, w *tool.Work, config []byte) error {
	var cfg struct {
		Import []importBlock `json:"import"`
	}
	if err := json.Unmarshal(config, &cfg); err != nil {
		return fmt.Errorf("read %s: %w", tool.ConfigFile, err)
	}
	if len(cfg.Import) == 0 {
		return nil
	}
	shown, err := w.Output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json")
	if err != nil {
		return err
	}
	var st struct {
		Values *struct {
			RootModule struct {
				Resources []struct {
					Address string `json:"address"`
				} `json:"resources"`
			} `json:"root_module"`
		} `json:"values"`
	}
	if err := json.Unmarshal([]byte(shown), &st); err != nil {
		return fmt.Errorf("read the state: %w", err)
	}
	inState := map[string]bool{}
	if st.Values != nil {
		for _, r := range st.Values.RootModule.Resources {
			inState[r.Address] = true
		}
	}
	api, err := proxmoxFromEnv()
	if err != nil {
		return err
	}
	live, err := api.usedVMIDs(ctx)
	if err != nil {
		return err
	}
	if errs := adoptionErrors(cfg.Import, inState, live); len(errs) > 0 {
		return fmt.Errorf("refusing to adopt:\n  %s", strings.Join(errs, "\n  "))
	}
	var res struct {
		Resource map[string]map[string]json.RawMessage `json:"resource"`
	}
	if err := json.Unmarshal(config, &res); err != nil {
		return fmt.Errorf("read %s: %w", tool.ConfigFile, err)
	}
	for _, name := range keysNotApplied(cfg.Import, res.Resource) {
		fmt.Fprintf(w.Stdout, "quarry: guest %s is adopted: its sshKeys and cloudInitUser are not applied; put keys into the guest yourself\n", name)
	}
	var diffs []string
	for _, imp := range cfg.Import {
		typ, name, _ := strings.Cut(imp.To, ".")
		if (typ != containerType && typ != vmType) || inState[imp.To] {
			continue
		}
		var data guestValues
		if err := json.Unmarshal(res.Resource[typ][name], &data); err != nil {
			return fmt.Errorf("read %s of %s: %w", tool.ConfigFile, imp.To, err)
		}
		node, vmid, _ := strings.Cut(imp.ID, "/")
		conf, err := getMap(ctx, api, fmt.Sprintf("/nodes/%s/%s/%s/config", node, map[string]string{containerType: "lxc", vmType: "qemu"}[typ], vmid))
		if err != nil {
			return err
		}
		for _, d := range unreadKeys(typ, conf, data) {
			diffs = append(diffs, fmt.Sprintf("guest %s: %s", name, d))
		}
	}
	if len(diffs) > 0 {
		return fmt.Errorf("refusing to adopt: the live guest differs from the data in keys that bpg reads as its default when unset, "+
			"so the import plan cannot show it; set them on the guest (pct set, qm set) or change the data:\n  %s", strings.Join(diffs, "\n  "))
	}
	return nil
}

// savedMoves is moves.json: the moves, and the config they were found for.
type savedMoves struct {
	Config string `json:"config"`
	Moves  []move `json:"moves"`
}

// checkMoves stops the plan when the data asks for moves OpenTofu cannot make, and saves them for
// quarry move.
func checkMoves(ctx context.Context, w *tool.Work, config []byte) error {
	_ = os.Remove(w.Path(movesFile))
	// The stored state can be out of date (a move by quarry move or by hand); a refresh-only plan
	// reads the guests as they are and writes nothing.
	defer os.Remove(w.Path(refreshFile))
	if _, err := w.Output(ctx, "tofu", "-chdir="+w.Dir, "plan", "-refresh-only", "-input=false", "-out="+refreshFile); err != nil {
		return err
	}
	shown, err := w.Output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json", refreshFile)
	if err != nil {
		return err
	}
	var refreshed struct {
		PriorState stateDoc `json:"prior_state"`
	}
	var cfg configDoc
	if err := json.Unmarshal([]byte(shown), &refreshed); err != nil {
		return fmt.Errorf("read the state: %w", err)
	}
	st := refreshed.PriorState
	if err := json.Unmarshal(config, &cfg); err != nil {
		return fmt.Errorf("read %s: %w", tool.ConfigFile, err)
	}
	moves, err := neededMoves(st, cfg)
	if err != nil || len(moves) == 0 {
		return err
	}
	if err := writeMoves(w, savedMoves{Config: sha(config), Moves: moves}); err != nil {
		return err
	}
	for _, m := range moves {
		fmt.Fprintln(w.Stdout, m)
	}
	return fmt.Errorf("the data asks for %d move(s) that OpenTofu cannot make; run quarry move, then quarry plan again", len(moves))
}

// Move makes the moves the last plan found, only if main.tf.json is still the config they were
// found for.
func Move(ctx context.Context, w *tool.Work) error {
	raw, err := os.ReadFile(w.Path(movesFile))
	if errors.Is(err, os.ErrNotExist) {
		return errors.New("no moves waiting; quarry plan finds them")
	}
	if err != nil {
		return fmt.Errorf("read %s: %w", movesFile, err)
	}
	var saved savedMoves
	if err := json.Unmarshal(raw, &saved); err != nil {
		return fmt.Errorf("read %s: %w", movesFile, err)
	}
	config, err := os.ReadFile(w.Path(tool.ConfigFile))
	if err != nil {
		return fmt.Errorf("read %s: %w", tool.ConfigFile, err)
	}
	if saved.Config != sha(config) {
		return fmt.Errorf("%s changed after the plan; plan again", tool.ConfigFile)
	}
	api, err := proxmoxFromEnv()
	if err != nil {
		return err
	}
	for i, m := range saved.Moves {
		fmt.Fprintln(w.Stdout, m)
		if err := api.runMove(ctx, m); err != nil {
			return fmt.Errorf("%s: %w", m, err)
		}
		// A move that is done must not run again after a later one fails.
		if err := writeMoves(w, savedMoves{Config: saved.Config, Moves: saved.Moves[i+1:]}); err != nil {
			return err
		}
	}
	if err := os.Remove(w.Path(movesFile)); err != nil {
		return err
	}
	fmt.Fprintln(w.Stdout, "moves done; run quarry plan")
	return nil
}

func sha(b []byte) string {
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:])
}

func writeMoves(w *tool.Work, saved savedMoves) error {
	raw, err := json.MarshalIndent(saved, "", "  ")
	if err != nil {
		return err
	}
	if err := os.WriteFile(w.Path(movesFile), raw, 0o644); err != nil {
		return fmt.Errorf("write %s: %w", movesFile, err)
	}
	return nil
}

// BeforePlan is the BeforePlan hook. The fill goes first: an apply that stopped before its fill
// leaves fill.json, and a plan before the fill updates the noise of the imported guests, which
// bpg restarts.
func BeforePlan(ctx context.Context, w *tool.Work, config []byte) error {
	if err := FillState(ctx, w); err != nil {
		return err
	}
	if err := checkAdoptions(ctx, w, config); err != nil {
		return err
	}
	return checkMoves(ctx, w, config)
}
