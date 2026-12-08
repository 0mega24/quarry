// Command quarry plans and applies a Proxmox configuration made by quarry.lib.config.
//
// The work folder is $QUARRY_DIR (default .quarry): main.tf.json, the OpenTofu state and the saved
// plan. Provider settings come from PROXMOX_VE_ENDPOINT, PROXMOX_VE_API_TOKEN and
// PROXMOX_VE_INSECURE.
package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/signal"

	"github.com/spf13/cobra"

	"github.com/0mega24/quarry/internal/plan"
)

// Exit codes. plan uses 0 and 2 like `tofu plan -detailed-exitcode`.
const (
	exitOK      = 0
	exitFailed  = 1
	exitChanges = 2
	exitUsage   = 64
)

// usageError marks a wrong command line, which exits with exitUsage.
type usageError struct{ error }

func main() {
	// Ctrl-C goes to the whole process group: OpenTofu stops cleanly and saves its state, and quarry
	// waits for it instead of dying first.
	signal.Notify(make(chan os.Signal, 1), os.Interrupt)
	os.Exit(run(context.Background(), os.Args[1:], os.Stdout, os.Stderr))
}

func run(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	code := exitOK
	root := newRoot(stdout, stderr, &code)
	root.SetArgs(args)
	if err := root.ExecuteContext(ctx); err != nil {
		fmt.Fprintf(stderr, "quarry: %v\n", err)
		if errors.As(err, &usageError{}) {
			fmt.Fprintln(stderr, root.UsageString())
			return exitUsage
		}
		return exitFailed
	}
	return code
}

func newRoot(stdout, stderr io.Writer, code *int) *cobra.Command {
	work := func() plan.Work {
		dir := os.Getenv("QUARRY_DIR")
		if dir == "" {
			dir = ".quarry"
		}
		return plan.Work{Dir: dir, Stdout: stdout, Stderr: stderr}
	}

	root := &cobra.Command{
		Use:           "quarry",
		Short:         "Plan and apply a Proxmox configuration made by quarry.lib.config",
		SilenceUsage:  true,
		SilenceErrors: true,
		Args: func(_ *cobra.Command, args []string) error {
			if len(args) > 0 {
				return usageError{fmt.Errorf("unknown command %q", args[0])}
			}
			return nil
		},
		RunE: func(*cobra.Command, []string) error {
			return usageError{errors.New("name a command")}
		},
	}
	root.SetOut(stdout)
	root.SetErr(stderr)
	root.SetFlagErrorFunc(func(_ *cobra.Command, err error) error { return usageError{err} })

	planCmd := &cobra.Command{
		Use:   "plan NIX-BUILD-ARGS...",
		Short: "Build the config, plan it, and save the plan if it has changes and passes the guards",
		Long: `Build the config with nix build NIX-BUILD-ARGS..., plan it with OpenTofu, and save the plan.

Exits 0 when there is nothing to change, 2 when a plan with changes is saved, and 1 when it refuses:
a guest to destroy that is not in quarry.retired, a guest to create whose VMID is in use, a disk
to detach from a VM, node networks and guests changed together, or moves that quarry move must
make first.`,
		Example: "  quarry plan .#proxmox",
		// The arguments belong to nix build (--impure, --expr ...), so cobra must not parse them.
		DisableFlagParsing: true,
		RunE: func(cmd *cobra.Command, args []string) error {
			if len(args) == 1 && (args[0] == "-h" || args[0] == "--help") {
				return cmd.Help()
			}
			if len(args) == 0 {
				return usageError{errors.New("plan needs the nix build arguments of the config, such as .#proxmox")}
			}
			changes, err := work().Plan(cmd.Context(), args)
			if changes {
				*code = exitChanges
			}
			return err
		},
	}

	applyCmd := &cobra.Command{
		Use:   "apply",
		Short: "Apply the saved plan, only if the config did not change since the plan",
		Args: func(_ *cobra.Command, args []string) error {
			if len(args) > 0 {
				return usageError{errors.New("apply takes no arguments")}
			}
			return nil
		},
		RunE: func(cmd *cobra.Command, _ []string) error {
			return work().Apply(cmd.Context())
		},
	}

	moveCmd := &cobra.Command{
		Use:   "move",
		Short: "Make the moves the last plan found (container volumes, VM migrations onto other storage)",
		Long: `Make, through the Proxmox API, the moves that quarry plan found and OpenTofu cannot make: a
container volume on another storage (the container is stopped while it moves), and a VM moving to
another node and other storage at once. Then run quarry plan again.`,
		Args: func(_ *cobra.Command, args []string) error {
			if len(args) > 0 {
				return usageError{errors.New("move takes no arguments")}
			}
			return nil
		},
		RunE: func(cmd *cobra.Command, _ []string) error {
			return work().Move(cmd.Context())
		},
	}

	root.AddCommand(planCmd, applyCmd, moveCmd)
	return root
}
