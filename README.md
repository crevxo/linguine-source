# Linguine

A menu bar battery manager for Apple silicon Macs. Built as a replacement for
AlDente, which puts most of its settings behind a paid licence.

Lithium batteries wear out fastest when held at 100%. Linguine stops charging
at a limit you choose -- 80% is the usual pick -- so a Mac that lives on its
charger stops sitting full all day.

## Using it

Click the menu bar icon and set the charge limit. That is the whole of the
basic use. The rest is optional:

- **Sailing mode** -- once the limit is reached, let the battery drift down a
  few percent before charging kicks in again, instead of trickling constantly.
- **Heat protection** -- pause charging when the battery runs hot.
- **Pause charging on sleep** -- don't top up while the lid is shut.
- **Auto discharge** -- if the battery is already above the limit, run it down
  to meet it rather than waiting.
- **Keep limit after quit** -- the limit stays applied even with the app closed.

The menu also shows live power flow -- what is going in, what is coming out --
and keeps a history of charge over time.

## Schedules

Timed actions, for the times a flat rule isn't enough: set the limit to a
value, top up to 100% (the night before a trip), calibrate, discharge to the
limit, or pause charging. Each repeats daily, on weekdays, weekly, every two
weeks, or monthly.

## Installing

Changing the charge limit means writing to the Mac's power controller, which
needs root. That work is done by a small helper (`helper/linguined`) installed
as a launch daemon -- it is the only part that ever needs your password, and
the app itself runs as you.

    ./build.sh          # produces dist/Linguine.app
    sudo ./install.sh   # installs the app and the root helper

`./uninstall.sh` removes both.

## Note

Apple silicon only. The app is ad-hoc signed, so the first launch needs a
right-click ▸ Open to get past Gatekeeper.
