# Third-party components

## Fonts

`iso/airootfs/usr/share/fonts/TTF/VarelaRound-Regular.ttf` is Varela Round,
Copyright 2023 The Varela Round Project Authors
(https://github.com/alefalefalef/Varela-Round-Hebrew/), with Reserved Font
Names 'Varela' and 'Varela Round'. It is licensed under the SIL Open Font
License 1.1; the licence text is
`iso/airootfs/usr/share/fonts/TTF/VarelaRound-OFL.txt`, which is also
installed in the live image.

## Slint

The installer window in `installer/crates/window` uses Slint under the Slint
Royalty-free Licence 2.0. Attribution is provided with the `AboutSlint`
widget shown in the installer sidebar on every screen. The Slint licence text is
in the release notices and at https://slint.dev/royalty-free.

## Packages

The ISO and installer pull packages from the Arch Linux and BOS repositories
at build time. Each package carries its own licence under
`/usr/share/licenses/`; they are not vendored into this repository.
