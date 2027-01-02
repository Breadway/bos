# Packaging software for BOS

| Change | Where to start |
| --- | --- |
| Arch packages on the image | [ISO package list](../../iso/packages.x86_64) |
| Bread desktop apps | [Bakery lockfile](../../iso/bread-lockfile.toml) |
| Package signing and publication | [Signing guide](../../docs/signed-repo.md) |

`breadlock` needs a root-owned PAM configuration, so it ships as a pacman
package. Desktop apps installed by Bakery on BOS use `/usr/local`, which
keeps them in system snapshots. User preferences live in the home directory.
