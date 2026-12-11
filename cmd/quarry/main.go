// Command quarry plans and applies a Proxmox configuration made by quarry.lib.config. The core
// (plan, apply, state, the import guard) is bedrock's; quarry adds its guards and the commands move
// and adopt.
//
// The work folder is $QUARRY_DIR (default ${XDG_STATE_HOME:-$HOME/.local/state}/quarry):
// main.tf.json, the OpenTofu state and the saved plan. Provider settings come from
// PROXMOX_VE_ENDPOINT, PROXMOX_VE_API_TOKEN and PROXMOX_VE_INSECURE.
package main

import (
	"fmt"
	"io"
	"os"

	"github.com/spf13/cobra"

	"github.com/0mega24/bedrock/tool"

	"github.com/0mega24/quarry/internal/plan"
)

// exitUnmatched is the exit code of adopt when the live guest has keys the data cannot express.
const exitUnmatched = 3

func main() {
	tool.Main(quarry(os.Stdout, os.Stderr))
}

// quarry is the tool for bedrock's core. stdout and stderr are for the commands of quarry.
func quarry(stdout, stderr io.Writer) tool.Tool {
	return tool.Tool{
		Name: "quarry",
		Hooks: tool.Hooks{
			BeforePlan: plan.BeforePlan,
			Guard:      plan.Guard,
			AfterGuard: plan.HoldImportNoise,
			AfterApply: plan.FillState,
		},
		ImportNoise: plan.ImportNoise,
		PlanLong: `Build the config with nix build NIX-BUILD-ARGS..., plan it with OpenTofu, and save the plan.

Exits 0 when there is nothing to change, 2 when a plan with changes is saved, and 1 when it refuses:
a guest to destroy that is not in quarry.retired, a guest to create whose VMID is in use, a guest
to adopt that is not on the data's node or of its kind or has an unset key that bpg reads as its
default, an import that also changes or replaces what it imports, a disk to detach from a VM,
node networks and guests changed together, or moves that quarry move must make first.`,
		PlanExample: "  quarry plan .#proxmox",
		Extra:       []*cobra.Command{moveCmd(stdout, stderr), adoptCmd(stdout, stderr)},
	}
}

func noArgs(what string) cobra.PositionalArgs {
	return func(_ *cobra.Command, args []string) error {
		if len(args) > 0 {
			return tool.Usagef("%s takes no arguments", what)
		}
		return nil
	}
}

func moveCmd(stdout, stderr io.Writer) *cobra.Command {
	return &cobra.Command{
		Use:   "move",
		Short: "Make the moves the last plan found (container volumes, VM migrations onto other storage)",
		Long: `Make, through the Proxmox API, the moves that quarry plan found and OpenTofu cannot make: a
container volume on another storage (the container is stopped while it moves), and a VM moving to
another node and other storage at once. Then run quarry plan again.`,
		Args: noArgs("move"),
		RunE: func(cmd *cobra.Command, _ []string) error {
			dir, err := tool.WorkDir("quarry")
			if err != nil {
				return err
			}
			return plan.Move(cmd.Context(), &tool.Work{Dir: dir, Stdout: stdout, Stderr: stderr})
		},
	}
}

func adoptCmd(stdout, stderr io.Writer) *cobra.Command {
	return &cobra.Command{
		Use:   "adopt NODE/VMID [NAME]",
		Short: "Print the data of a live guest, with origin = \"adopted\", as a Nix file",
		Long: `Read the guest NODE/VMID through the Proxmox API (read only) and print its data in quarry's
schema as a Nix file with origin = "adopted": config, disks, network, pool, firewall, HA and replication.
NAME is the guest's name in the data; without it, the guest's host name.

Live keys that quarry cannot express are listed in a comment at the top of the file, and the
command then exits 3. The import plan of the file, without such keys, changes nothing.`,
		Example: "  quarry adopt pve-1/241 > hosts/web-01/proxmox.nix",
		Args: func(_ *cobra.Command, args []string) error {
			if len(args) < 1 || len(args) > 2 {
				return tool.Usagef("adopt takes NODE/VMID and an optional NAME")
			}
			return nil
		},
		RunE: func(cmd *cobra.Command, args []string) error {
			name := ""
			if len(args) == 2 {
				name = args[1]
			}
			unmatched, err := plan.Adopt(cmd.Context(), args[0], name, stdout)
			if err == nil && len(unmatched) > 0 {
				fmt.Fprintf(stderr, "quarry: %d live key(s) that quarry cannot express; see the comment at the top\n", len(unmatched))
				return tool.ExitCode(exitUnmatched)
			}
			return err
		},
	}
}
