# cronos Arch self-hosted runner

This optional setup registers the physical Arch Linux x86_64 machine as a repository-level GitHub Actions runner.

## One-command setup

First open [GitHub's new self-hosted runner page](https://github.com/sunxsaturn/cronos/settings/actions/runners/new). Choose **Linux** and **x64**. GitHub displays a temporary runner registration token inside the `config.sh` command. Copy only the token value; it expires after one hour.

Then run:

```bash
curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/scripts/setup-self-hosted-runner-v6.sh | bash
```

Paste the temporary token when requested. The input is hidden and the token is used only to register the runner; it is not saved by the setup script.

The script downloads the latest stable official GitHub Actions runner, verifies the archive against GitHub's published SHA-256 digest, registers the machine with the custom label `cronos-arch`, and enables a user-level systemd service. It does not use sudo, request a personal access token, create system accounts, write under /opt, or change system-file ownership and permissions.

## Execution identity and safety

- Runner files are installed in `~/.local/share/cronos/actions-runner`; the service unit is installed in `~/.config/systemd/user/cronos-actions-runner.service`.
- The runner runs as the signed-in desktop user, not as a separate restricted system account. Jobs can access files readable by that user. This is the rootless tradeoff required when the session cannot elevate privileges.
- The service uses `NoNewPrivileges=yes` and a private umask. No pacman packages are installed or upgraded.
- Pull-request workflows remain on GitHub-hosted runners. The Arch machine is targeted only by the trusted push-to-`main` validation job. Do not route public-repository pull requests or untrusted workflow code to this persistent runner.
- The user service starts with the user's systemd session. It remains online while that user service manager is running; availability after logout depends on the machine's user lingering configuration.
- This runner does not replace physical desktop validation that must occur in the logged-in desktop session.

## Status

Check the user service with:

```bash
systemctl --user status cronos-actions-runner.service
```

The repository CI run will show the Arch physical-runner validation job after GitHub reports this runner online. A committed setup script or successful registration is not itself evidence that the runner completed a CI job.

## Removal

To remove it, stop the service, unregister the runner from **Repository Settings → Actions → Runners**, then remove the runner directory and user service file. Do not remove the directory while the runner remains registered.
