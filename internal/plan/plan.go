package plan

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
)

// The files in the work folder. main.tf.json and the state are OpenTofu's; the plan and its hash
// are what apply checks; moves.json is what quarry move does.
const (
	configFile = "main.tf.json"
	planFile   = "plan.bin"
	hashFile   = "plan.sha256"
	movesFile  = "moves.json"

	// fillFile holds the import noise that apply writes into the state (importFills).
	fillFile = "fill.json"

	// refreshFile is a refresh-only plan, kept only while quarry plan looks for moves.
	refreshFile = "refresh.bin"
)

// Work runs the tools in one work folder, with their output going to the user.
type Work struct {
	Dir    string
	Stdout io.Writer
	Stderr io.Writer
}

// Plan builds the config with `nix build NIXARGS...`, plans it, and saves the plan when it has
// changes and passes the guards. It reports whether a plan with changes was saved.
func (w Work) Plan(ctx context.Context, nixArgs []string) (bool, error) {
	if err := os.MkdirAll(w.Dir, 0o755); err != nil {
		return false, fmt.Errorf("make the work folder: %w", err)
	}
	unlock, err := w.lock()
	if err != nil {
		return false, err
	}
	defer unlock()
	// An apply that stopped before its fill leaves fill.json. The fill goes first: else the plan
	// updates the noise of the imported guests, and bpg restarts them.
	if err := w.fillState(ctx); err != nil {
		return false, err
	}
	// Building the config also builds every guest image it names.
	built, err := w.output(ctx, "nix", append([]string{"build", "--no-link", "--print-out-paths"}, nixArgs...)...)
	if err != nil {
		return false, err
	}
	src := strings.TrimSpace(built)
	if strings.Contains(src, "\n") {
		return false, fmt.Errorf("nix build %s gave more than one output; name the config alone", strings.Join(nixArgs, " "))
	}
	config, err := os.ReadFile(src)
	if err != nil {
		return false, fmt.Errorf("read the built config: %w", err)
	}
	if err := os.WriteFile(w.path(configFile), config, 0o644); err != nil {
		return false, fmt.Errorf("write %s: %w", configFile, err)
	}
	w.dropPlan()

	if _, err := w.output(ctx, "tofu", "-chdir="+w.Dir, "init", "-input=false"); err != nil {
		return false, err
	}
	if err := w.checkAdoptions(ctx, config); err != nil {
		return false, err
	}
	if err := w.checkMoves(ctx, config); err != nil {
		return false, err
	}
	changes, err := w.tofuPlan(ctx)
	if err != nil || !changes {
		w.dropPlan()
		return false, err
	}
	if err := w.guard(ctx, config); err != nil {
		w.dropPlan()
		return false, err
	}
	if config, err = w.holdImportNoise(ctx, config); err != nil {
		w.dropPlan()
		return false, err
	}
	if err := os.WriteFile(w.path(hashFile), []byte(sha(config)+"\n"), 0o644); err != nil {
		w.dropPlan()
		return false, fmt.Errorf("write %s: %w", hashFile, err)
	}
	return true, nil
}

// Apply applies the saved plan, only if main.tf.json is still the config it was made from.
func (w Work) Apply(ctx context.Context) error {
	noPlan := errors.New("no saved plan with changes; run quarry plan first")
	unlock, err := w.lock()
	if errors.Is(err, os.ErrNotExist) {
		return noPlan
	}
	if err != nil {
		return err
	}
	defer unlock()
	want, err := os.ReadFile(w.path(hashFile))
	if errors.Is(err, os.ErrNotExist) {
		return noPlan
	}
	if err != nil {
		return fmt.Errorf("read %s: %w", hashFile, err)
	}
	config, err := os.ReadFile(w.path(configFile))
	if err != nil {
		return fmt.Errorf("read %s: %w", configFile, err)
	}
	if strings.TrimSpace(string(want)) != sha(config) {
		return fmt.Errorf("%s changed after the plan; plan again", configFile)
	}
	err = w.run(ctx, "tofu", "-chdir="+w.Dir, "apply", "-input=false", planFile)
	// Also after a failed apply: an import that went in must not keep the noise, or the next
	// plan updates it and bpg restarts the guest.
	if ferr := w.fillState(ctx); ferr != nil {
		return errors.Join(err, ferr)
	}
	if err != nil {
		return err
	}
	w.dropPlan()
	return nil
}

// holdImportNoise plans again when the saved plan imports guests and also writes bpg's defaults
// into them (importFills), with those attributes held, so the apply only imports. It saves the
// values for fillState and returns the config of the new plan.
func (w Work) holdImportNoise(ctx context.Context, config []byte) ([]byte, error) {
	changes, err := w.importChanges(ctx)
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
	if err := os.WriteFile(w.path(configFile), held, 0o644); err != nil {
		return nil, fmt.Errorf("write %s: %w", configFile, err)
	}
	if err := os.WriteFile(w.path(fillFile), raw, 0o644); err != nil {
		return nil, fmt.Errorf("write %s: %w", fillFile, err)
	}
	fmt.Fprintln(w.Stdout, "\nquarry: the import also writes bpg's defaults, and bpg restarts a guest for that; "+
		"planning again with them held (quarry writes them into the state after the apply)")
	if _, err := w.tofuPlan(ctx); err != nil {
		return nil, err
	}
	if err := w.guard(ctx, held); err != nil {
		return nil, err
	}
	if changes, err = w.importChanges(ctx); err != nil {
		return nil, err
	}
	if names := importUpdates(changes); len(names) > 0 {
		return nil, fmt.Errorf("refusing an import that still changes the guest: %s", strings.Join(names, " "))
	}
	return held, nil
}

// importChanges reads the resource changes of the saved plan.
func (w Work) importChanges(ctx context.Context) ([]importChange, error) {
	shown, err := w.output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json", planFile)
	if err != nil {
		return nil, err
	}
	var saved struct {
		ResourceChanges []importChange `json:"resource_changes"`
	}
	if err := json.Unmarshal([]byte(shown), &saved); err != nil {
		return nil, fmt.Errorf("read the saved plan: %w", err)
	}
	return saved.ResourceChanges, nil
}

// fillState writes the import noise that the plan held (fillFile) into the state.
func (w Work) fillState(ctx context.Context) error {
	raw, err := os.ReadFile(w.path(fillFile))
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
	pulled, err := w.output(ctx, "tofu", "-chdir="+w.Dir, "state", "pull")
	if err != nil {
		return err
	}
	filled, hit, err := fillAttributes([]byte(pulled), fills)
	if err != nil {
		return err
	}
	if hit {
		if err := w.pushState(ctx, "filled.tfstate", filled); err != nil {
			return fmt.Errorf("%w; do not apply a plan that updates the imported guests: bpg would restart them", err)
		}
		// A state that OpenTofu cannot read stops every later plan: put the pulled one back.
		if _, err := w.output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json"); err != nil {
			if perr := w.pushState(ctx, "pulled.tfstate", []byte(pulled), "-force"); perr != nil {
				return fmt.Errorf("the filled state does not read (%w), and putting the pulled state back failed: %w", err, perr)
			}
			return fmt.Errorf("the filled state does not read (%w); the state before the fill is back, and %s stays", err, fillFile)
		}
	}
	return os.Remove(w.path(fillFile))
}

// pushState writes a state to the work folder as name and pushes it with tofu state push ARGS.
func (w Work) pushState(ctx context.Context, name string, state []byte, args ...string) error {
	if err := os.WriteFile(w.path(name), state, 0o600); err != nil {
		return fmt.Errorf("write %s: %w", name, err)
	}
	defer os.Remove(w.path(name))
	return w.run(ctx, "tofu", append([]string{"-chdir=" + w.Dir, "state", "push"}, append(args, name)...)...)
}

// tofuPlan saves a plan and reports whether it has changes (tofu's -detailed-exitcode 2).
func (w Work) tofuPlan(ctx context.Context) (bool, error) {
	err := w.run(ctx, "tofu", "-chdir="+w.Dir, "plan", "-input=false", "-detailed-exitcode", "-out="+planFile)
	var exit *exec.ExitError
	if errors.As(err, &exit) && exit.ExitCode() == 2 {
		return true, nil
	}
	return false, err
}

// guard refuses a saved plan that deletes a guest not in quarry.retired, changes node networks and
// guests together, or creates a guest whose VMID is in use.
func (w Work) guard(ctx context.Context, config []byte) error {
	shown, err := w.output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json", planFile)
	if err != nil {
		return err
	}
	var saved struct {
		ResourceChanges []resourceChange `json:"resource_changes"`
	}
	if err := json.Unmarshal([]byte(shown), &saved); err != nil {
		return fmt.Errorf("read the saved plan: %w", err)
	}
	var cfg struct {
		Locals struct {
			Retired []string `json:"quarry_retired"`
		} `json:"locals"`
		Import []importBlock `json:"import"`
	}
	if err := json.Unmarshal(config, &cfg); err != nil {
		return fmt.Errorf("read %s: %w", configFile, err)
	}

	if names := refusedDeletes(saved.ResourceChanges, cfg.Locals.Retired); len(names) > 0 {
		return fmt.Errorf("refusing to destroy guests not in quarry.retired: %s", strings.Join(names, " "))
	}
	var imported struct {
		ResourceChanges []importChange `json:"resource_changes"`
	}
	if err := json.Unmarshal([]byte(shown), &imported); err != nil {
		return fmt.Errorf("read the saved plan: %w", err)
	}
	if lines := importsWithChanges(imported.ResourceChanges); len(lines) > 0 {
		return fmt.Errorf("refusing to import objects and change them in one apply; make the data match the live guest (quarry adopt writes it), adopt, then change it:\n  %s", strings.Join(lines, "\n  "))
	}
	if names := noiseUpdates(imported.ResourceChanges, cfg.Import); len(names) > 0 {
		return fmt.Errorf("refusing to update adopted guests in import noise only, which bpg writes with a restart: %s; "+
			"the state lost the values quarry writes after the import (fill.json); remove each from the state "+
			"(tofu -chdir=<work folder> state rm <address>) and plan again to import it again", strings.Join(names, " "))
	}
	if disks := droppedDisks(saved.ResourceChanges); len(disks) > 0 {
		return fmt.Errorf("refusing to detach VM disks, which would lose their data: %s; keep each mount's slot, or retire the guest", strings.Join(disks, ", "))
	}
	if mixesNodeNetworkAndGuests(saved.ResourceChanges) {
		return errors.New("refusing a plan that changes node networks and guests together; apply the node network change alone first")
	}
	if !createsGuest(saved.ResourceChanges) {
		return nil
	}
	api, err := proxmoxFromEnv()
	if err != nil {
		return err
	}
	used, err := api.usedVMIDs(ctx)
	if err != nil {
		return err
	}
	if ids := takenVMIDs(saved.ResourceChanges, used); len(ids) > 0 {
		return fmt.Errorf("refusing to create guests with VMIDs already in use: %v", ids)
	}
	return nil
}

// checkAdoptions stops the plan when an adopted guest that is not in the state yet does not exist
// as the data says: OpenTofu would fail on the import with a less clear error.
func (w Work) checkAdoptions(ctx context.Context, config []byte) error {
	var cfg struct {
		Import []importBlock `json:"import"`
	}
	if err := json.Unmarshal(config, &cfg); err != nil {
		return fmt.Errorf("read %s: %w", configFile, err)
	}
	if len(cfg.Import) == 0 {
		return nil
	}
	shown, err := w.output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json")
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
		return fmt.Errorf("read %s: %w", configFile, err)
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
			return fmt.Errorf("read %s of %s: %w", configFile, imp.To, err)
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
func (w Work) checkMoves(ctx context.Context, config []byte) error {
	_ = os.Remove(w.path(movesFile))
	// The stored state can be out of date (a move by quarry move or by hand); a refresh-only plan
	// reads the guests as they are and writes nothing.
	defer os.Remove(w.path(refreshFile))
	if _, err := w.output(ctx, "tofu", "-chdir="+w.Dir, "plan", "-refresh-only", "-input=false", "-out="+refreshFile); err != nil {
		return err
	}
	shown, err := w.output(ctx, "tofu", "-chdir="+w.Dir, "show", "-json", refreshFile)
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
		return fmt.Errorf("read %s: %w", configFile, err)
	}
	moves, err := neededMoves(st, cfg)
	if err != nil || len(moves) == 0 {
		return err
	}
	if err := w.writeMoves(savedMoves{Config: sha(config), Moves: moves}); err != nil {
		return err
	}
	for _, m := range moves {
		fmt.Fprintln(w.Stdout, m)
	}
	return fmt.Errorf("the data asks for %d move(s) that OpenTofu cannot make; run quarry move, then quarry plan again", len(moves))
}

// Move makes the moves the last plan found, only if main.tf.json is still the config they were
// found for.
func (w Work) Move(ctx context.Context) error {
	raw, err := os.ReadFile(w.path(movesFile))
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
	config, err := os.ReadFile(w.path(configFile))
	if err != nil {
		return fmt.Errorf("read %s: %w", configFile, err)
	}
	if saved.Config != sha(config) {
		return fmt.Errorf("%s changed after the plan; plan again", configFile)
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
		if err := w.writeMoves(savedMoves{Config: saved.Config, Moves: saved.Moves[i+1:]}); err != nil {
			return err
		}
	}
	if err := os.Remove(w.path(movesFile)); err != nil {
		return err
	}
	fmt.Fprintln(w.Stdout, "moves done; run quarry plan")
	return nil
}

func sha(b []byte) string {
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:])
}

func (w Work) writeMoves(saved savedMoves) error {
	raw, err := json.MarshalIndent(saved, "", "  ")
	if err != nil {
		return err
	}
	if err := os.WriteFile(w.path(movesFile), raw, 0o644); err != nil {
		return fmt.Errorf("write %s: %w", movesFile, err)
	}
	return nil
}

// lock holds the work folder for one plan or apply, until the returned func runs. Another run in
// the same folder would change the state between fillState's pull and push.
func (w Work) lock() (func(), error) {
	dir, err := os.Open(w.Dir)
	if err != nil {
		return nil, fmt.Errorf("open the work folder: %w", err)
	}
	if err := syscall.Flock(int(dir.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		dir.Close()
		return nil, fmt.Errorf("another quarry plan or apply runs in %s: %w", w.Dir, err)
	}
	return func() { dir.Close() }, nil
}

func (w Work) path(name string) string { return filepath.Join(w.Dir, name) }

// dropPlan removes a saved plan, so apply never runs one that did not pass.
func (w Work) dropPlan() {
	_ = os.Remove(w.path(planFile))
	_ = os.Remove(w.path(hashFile))
}

// run runs a tool with its output going to the user.
func (w Work) run(ctx context.Context, name string, args ...string) error {
	cmd := exec.CommandContext(ctx, name, args...)
	cmd.Stdout, cmd.Stderr = w.Stdout, w.Stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("%s %s: %w", name, verb(args), err)
	}
	return nil
}

// output runs a tool and returns its standard output; its errors go to the user.
func (w Work) output(ctx context.Context, name string, args ...string) (string, error) {
	var out bytes.Buffer
	cmd := exec.CommandContext(ctx, name, args...)
	cmd.Stdout, cmd.Stderr = &out, w.Stderr
	if err := cmd.Run(); err != nil {
		return "", fmt.Errorf("%s %s: %w", name, verb(args), err)
	}
	return out.String(), nil
}

// verb names the subcommand of a tool call for error messages, past tofu's -chdir.
func verb(args []string) string {
	for _, a := range args {
		if !strings.HasPrefix(a, "-") {
			return a
		}
	}
	return ""
}
