# Recover after an update

Use this procedure for a BOS installation with Btrfs and Snapper. A root
snapshot includes system files and Bakery apps under `/usr/local`. Back up
your home directory separately.

## Try a snapshot first

1. Restart and look for snapshots in rEFInd (UEFI) or GRUB (legacy BIOS).
2. Boot a snapshot from before the update. Note its number.
3. Check that you can sign in and that the original problem is gone.
   Booting a snapshot leaves the installed root in place.

## Make the working snapshot permanent

Save your work. The restore command reboots the machine on success. Run it
from the installed system or a booted snapshot. The live USB cannot run it.

```sh
sudo snapper -c root list
```

Match the number and date to the snapshot you tested. For example, if the
working snapshot is **42**, run `sudo bos-restore-snapshot 42` and type
`RESTORE 42` at the prompt. Use your own number in both places.

The [restore tool](../iso/airootfs/usr/local/bin/bos-restore-snapshot) makes a
writable copy at `@` and keeps the previous root as `@.broken-<timestamp>`.
After rebooting, choose the normal BOS entry and check the system again.

If no snapshot boots, use the live USB to back up your files before attempting
repairs. For a firmware signature error, check [Secure Boot](secure-boot.md).
