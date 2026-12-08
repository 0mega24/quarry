# A deploy, traced

One real run of the walkthrough VM (`vm-01`, VMID 302) on the test cluster, 8 December 2026, from
the first `quarry plan` to a booted VM. Times are seconds from the start. The API calls are taken
from the node's own access log, so this is what happened, not what the docs say should happen.

| Step | Time | What ran | API calls |
|---|---|---|---|
| `quarry plan` | 0 to 294 s | `nix build` of the dev shell, the NixOS system and the 2.4 GB qcow2 image; `tofu init`; refresh; plan; guards | 1: is VMID 302 free? |
| `quarry apply`: image | 297 to 312 s | Upload of the qcow2 to `local:import`, then the node's `imgcopy` task | 7 |
| `quarry apply`: VM | 312 to 351 s | `qmcreate` (15 s, copies the image into the root disk), `resize` to 8 GB (22 s), `qmstart` (2 s) | 52, most of them task polls once a second |
| `quarry apply`: wait | 351 to 380 s | The provider asks the guest agent for the VM's addresses every 4 s; it fails until the guest has booted | 10 (6 failed with HTTP 500, as expected) |
| Inside the VM | 351 to about 372 s | OVMF, systemd-boot, kernel; the initrd grows the root to 8 GB; cloud-init sets the address and key; systemd formats and mounts `/srv/data` | none |
| `quarry plan` again | 22 s | Two refreshes (the move check and the plan) | 14 reads; No changes |

Three things to take from it:

1. **Proxmox hears nothing during the build.** For the first 294 seconds, everything happens on
   your machine and the Nix builders. A mistake in the data stops there, before any API call.
2. **The image is copied twice on the node:** once as the uploaded file (`imgcopy`), once into the
   VM's disk (`qmcreate` with `import-from`). Both are local disk copies; the network carries it
   once.
3. **`apply` waits for the guest agent.** When it returns, the VM is up far enough to report its
   address. A VM without a guest agent must say so in its data, or the wait times out.

The interactive version of this trace, with a timeline of every call, is the page
"quarry VM deploy trace".
