# Linguine

A menu bar battery manager for Apple silicon Macs.

Batteries age faster when they stay near full. Linguine stops charging at the
limit you choose. Use a lower limit for a Mac that is usually plugged in.

## Using it

Click the menu bar icon and set the charge limit. Other features are optional:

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

Schedule a limit change, Charge to Full Now, calibration, discharge to the limit, or a
charging pause. Each task can repeat daily, on weekdays, weekly, every two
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
