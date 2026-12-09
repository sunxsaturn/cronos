# cronos Arch self-hosted runner

This optional setup registers the physical Arch Linux x86_64 machine as a repository-level GitHub Actions runner.

## One-command setup

Create a **fine-grained personal access token** for only `sunxsaturn/cronos` with the repository permission **Administration: Read and write**. Your GitHub account must have repository administrator access. The token is used once to request a one-hour registration token; the setup script does not save the personal access token.

Run this single command in a terminal on the Arch machine:

```bash
curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/scripts/setup-self-hosted-runner-v2.sh | bash
```

The script asks for the fine-grained token with hidden terminal input. It downloads the latest stable official GitHub Actions runner, verifies the archive against GitHub's published SHA-256 digest, and registers the machine with the custom label `cronos-arch`.

## Isolation and safety

- The runner is installed separately at `/opt/cronos-actions-runner`; an existing runner under `/opt/actions-runner` is not modified.
- The service runs as the restricted `cronos-runner` system account, with no login shell, no sudo access, and no access to the desktop user's home directory.
- No pacman packages are installed or upgraded by this setup script.
- The runner is started as a systemd service.
- Pull-request workflows remain on GitHub-hosted runners. The Arch machine is targeted only by the trusted push-to-`main` validation job. Public-repository pull requests must not execute on a persistent self-hosted runner because untrusted workflow code can compromise that machine.
- This runner does not replace physical desktop validation that must occur in the logged-in desktop session.

## Status

Check the service locally with:

```bash
sudo /opt/cronos-actions-runner/svc.sh status
```

The repository CI run will show the Arch physical-runner validation job after GitHub reports this runner online. A committed setup script or successful registration is not itself evidence that the runner completed a CI job.

## Removal

Do not delete the runner directory manually while it remains registered. To remove it properly, first stop and uninstall the service and unregister it from **Repository Settings → Actions → Runners**. This is intentionally a separate, deliberate operation.
