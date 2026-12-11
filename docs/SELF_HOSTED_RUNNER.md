# cronos Arch self-hosted runner

The owner's physical Arch Linux x86_64 machine is the **only permitted CI runner** for cronos. The workflow has no GitHub-hosted jobs and targets only the custom `cronos-arch` runner label.

## Runner setup

The previous registration was lost from the machine during the clean Arch reinstall. The runner must be registered again before queued CI jobs can execute.

Open [GitHub's new self-hosted runner page](https://github.com/sunxsaturn/cronos/settings/actions/runners/new). Choose **Linux** and **x64**. GitHub displays a temporary runner registration token inside the `config.sh` command. Copy only the token value; it expires after one hour.

Then run:

```bash
curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/scripts/setup-self-hosted-runner-v7.sh | bash
```

Paste the temporary token when requested. The input is hidden and the token is used only to register the runner; it is not saved by the setup script. The setup replaces a stale registration with the same runner name, which is expected after the OS reinstall.

The script rejects symlinked path components under HOME, downloads the latest stable official GitHub Actions runner over HTTPS (including HTTPS-only release redirects), verifies the archive against GitHub's published SHA-256 digest, registers the machine with the custom label `cronos-arch`, and enables a user-level systemd service. It does not use sudo, request a personal access token, create system accounts, write under /opt, or change system-file ownership and permissions.

## Execution identity and safety

- Runner files are installed in `~/.local/share/cronos/actions-runner`; the service unit is installed in `~/.config/systemd/user/cronos-actions-runner.service`.
- The runner executes as the signed-in desktop user. Jobs can access files readable by that user; this is the rootless tradeoff for running without privilege escalation.
- The service uses `NoNewPrivileges=yes` and a private umask. CI does not install or upgrade pacman packages.
- All jobs use `runs-on: [self-hosted, linux, x64, cronos-arch]`. No `ubuntu-latest`, `windows-latest`, `macos-latest`, or other GitHub-hosted runner is permitted.
- Workflows run on trusted pushes to `main` and manual dispatch only. Pull-request triggers are intentionally disabled: never run untrusted public pull-request code on this persistent desktop machine.
- The user service starts with the user's systemd session. It remains online while that user service manager is running; availability after logout depends on the machine's user lingering configuration. Keep the desktop powered on and the user session active while CI work is expected.
- CI tests run in the user's account but are designed to use temporary directories and mocks. They must not install packages, alter disks, change the live desktop configuration, or touch personal files.
- Automated CLI tests are not a substitute for graphical-session validation, a clean-install test, or AMD hardware validation.

## Status

The workflow is configured to use only this machine. Following the clean reinstall, the runner is **not yet re-registered**. After setup, check the service with:

```bash
systemctl --user status cronos-actions-runner.service
```

A successful GitHub Actions run must show the `Arch Linux — owner machine only` job and a `cronos-arch` runner. A committed setup script or successful runner registration is not itself evidence that CI completed.

## Removal

To remove it, stop the service, unregister the runner from **Repository Settings → Actions → Runners**, then remove the runner directory and user service file. Do not remove the directory while the runner remains registered.
