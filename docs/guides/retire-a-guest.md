# Retire a guest

Destroy a guest on purpose, with its disks.

quarry never destroys a guest because its entry is gone. That protects you from a deleted line or
a bad merge.

## Before you start

- The guest's disks go with it. Take a backup first if you need its data.

## Steps

1. Take the guest out of `quarry.guests`.
2. Add its name to the retired list:

   ```nix
   quarry.retired = [ "web-01" ];
   ```

3. `quarry plan .#proxmox` shows the guest and its seed image as destroyed. `quarry apply`.

## Check it worked

`quarry plan .#proxmox` shows no changes, and the guest's VMID is gone from the node
(`pct list` or `qm list`).

Leave the name in `retired` for a while: it documents that the guest went on purpose. Take it out
when you like; it has no effect once the guest is gone.

## Make a guest again from scratch

The seed image is used only when the guest is created. To start a guest from a new image (a
different root file system, say), retire it, apply, then put it back with the same data and apply
again.
