# Cronos host firewall

Cronos provides a conservative host firewall using the official Arch `nftables` package. The policy is a dedicated table, `inet cronos_filter`, rather than a flush or replacement of the global ruleset.

## Policy

- Input: drop unsolicited inbound traffic by default.
- Accept loopback and established/related connections.
- Permit DHCPv4/v6 replies to the local client ports so NetworkManager can obtain leases.
- Permit essential ICMP errors and IPv6 neighbour/router discovery.
- Forward: drop all forwarded traffic.
- Output: accept outbound traffic.
- Open no inbound TCP or UDP application ports.

This keeps ordinary outbound networking and replies to client-initiated connections available while preventing unsolicited inbound services by default. The only new inbound UDP exceptions are DHCP server replies to client ports 68 and 546; no application service port is opened. It does not enable SSH, file sharing, game servers, remote desktop, or any other listener.

## Safe setup

`scripts/configure-firewall.sh` defaults to `--dry-run`, which does not query or change the live firewall. Applying the policy requires root and an exact interactive confirmation.

Before installing, it:
- checks for active or enabled UFW, firewalld, nftables, iptables or ip6tables managers;
- refuses any non-empty live nftables ruleset rather than flushing or merging it;
- validates the proposed nftables policy and systemd unit;
- refuses existing Cronos config/unit files, symlinks and conflicting paths.

It installs a dedicated config under `/etc/cronos/firewall.nft` and a systemd unit that loads only `inet cronos_filter`. Stopping the unit deletes only that table. If service activation fails, the helper rolls back only files it created.

`--apply --yes` exists only for a main-installer transaction that has already received the user's explicit approval. It is not an unattended-update mechanism. Do not disable another active firewall manager to make Cronos setup pass; the conflict is a deliberate safety stop.

## Validation

The owner-machine CI test uses mocked nftables and systemd commands. It covers the read-only preview, root-only apply gate, non-empty ruleset and third-party firewall refusal, syntax/unit validation failures, isolated first-time installation, non-overwrite behavior and rollback on activation failure. When the nftables executable is already installed on the runner, CI also runs its parser in check-only mode.

A successful test does not mean a live firewall has been enabled on the user's machine. Fresh-install acceptance must verify networking, DHCP, DNS, IPv6, VPN behavior and all required desktop workflows before enabling the service.
