# Cronos base services

Cronos manages only NetworkManager and Bluetooth as required host services. The helper does not modify NetworkManager connection profiles, Wi-Fi credentials, resolver configuration, or Bluetooth pairing data.

## Service policy

- Enable and start `NetworkManager.service`.
- Enable and start `bluetooth.service`.
- Permit `iwd.service` as a NetworkManager Wi-Fi backend.
- Refuse to layer over active or enabled `systemd-networkd.service`, `connman.service`, or `dhcpcd.service`.
- Refuse masked, failed, static, missing, or otherwise unsupported target service states.
- Leave PipeWire/WirePlumber under their normal user-session socket activation.
- Leave SDDM for the final login-stage transaction; this helper does not start a display manager or change the default systemd target.

## Apply behavior

`scripts/configure-base-services.sh` defaults to `--dry-run` and reads service state without changing it. `--apply` requires root and the exact confirmation `yes`. The `--apply --yes` option is reserved for a main installer transaction after prior user approval.

Before changing a service, the helper records its existing enabled/active state. It performs only the missing action (enable, start, or enable --now) and verifies both states. If a later service fails, rollback restores the previous enabled/active state of each service changed by this transaction. Services that were already running are not stopped.

## Validation

The owner-machine test uses a mock systemd manager and a rootless user namespace for apply cases. It checks dry-run purity, alternate-manager conflict refusal, masked-unit refusal, idempotent no-op behavior, successful activation, partial failure rollback, and preservation of a service that was active before the transaction.

Fresh-install acceptance still needs to verify DHCP, DNS, Wi-Fi, Ethernet, Bluetooth discovery/pairing, IPv6 and VPN operation on the actual target. SDDM startup is a separate final-stage action.
