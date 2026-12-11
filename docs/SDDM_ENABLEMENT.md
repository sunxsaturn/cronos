# Cronos final SDDM enablement

The SDDM theme installer and the SDDM service enablement are separate steps. The theme must be installed and selected before the display manager is enabled.

`scripts/enable-sddm.sh` is the final login-stage transaction:
- defaults to a read-only preview;
- requires root and exact confirmation `yes` to apply;
- checks that the Cronos theme and `50-cronos-theme.conf` already exist and select `Current=cronos`;
- refuses active/enabled GDM, LightDM, Ly, greetd or LXDM;
- refuses a display-manager alias pointing to a different manager;
- permits only the normal `multi-user.target` or `graphical.target` starting state;
- enables `sddm.service` and selects `graphical.target`;
- never starts or restarts SDDM during installation. The installer stays in the current TTY and explicitly tells the user to reboot to enter Cronos. An already-active SDDM service is left untouched.

This means installation never switches the user into the greeter. The login greeter starts on the next normal boot. If a command fails, only changes made by this transaction are rolled back. A repeat run is idempotent.

The helper does not start/restart the greeter, log out, or reboot the system. The theme metadata explicitly selects Qt 6 so SDDM does not choose an incompatible greeter binary. On a machine with an existing display manager or custom systemd default target, it stops and preserves that configuration.

Automated owner-machine tests cover the read-only preview, missing theme, conflicting display manager, custom target, masked SDDM, successful enablement, idempotent apply and rollback after a failed target switch. A real graphical login on fresh Arch hardware remains a release gate.
