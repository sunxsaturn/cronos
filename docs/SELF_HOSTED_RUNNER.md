# cronos Arch self-hosted runner

The owner's physical Arch Linux x86_64 machine is the **only permitted CI runner** for cronos. The workflow has no GitHub-hosted jobs and targets only the custom `cronos-arch` runner label.

## Current status

The runner executed owner-machine CI run [#959](https://github.com/sunxsaturn/cronos/actions/runs/48912500336) successfully on **2026-12-11 at 22:24 BRT**. Its job also confirmed the runner service was active and both system and user failed-unit counts were zero. Do not re-register an already working runner. The setup script recognizes a valid existing registration and only enables/starts its user service.

Check its current local service state with:

```bash
systemctl --user status cronos-actions-runner.service
```

## Runner setup and recovery

After a clean Arch reinstall, or only when the registration is genuinely missing, open [GitHub's new self-hosted runner page](https://github.com/sunxsaturn/cronos/settings/actions/runners/new). Choose **Linux** and **x64**. Copy only the temporary token from GitHub's `config.sh` command; it expires after one hour.

Run:

```bash
curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/scripts/setup-self-hosted-runner-v7.sh | bash
```

Paste the temporary token when requested. Input is hidden and the token is used only for registration; it is not saved by the setup script.

The setup script rejects symlinked path components under HOME, downloads the latest stable official GitHub Actions runner over HTTPS (including HTTPS-only release redirects), verifies the archive against GitHub's published SHA-256 digest, registers the machine with the custom label `cronos-arch`, and enables a user-level systemd service. It does not use sudo, request a personal access token, create system accounts, write under `/opt`, or change system-file ownership and permissions.

## Execution identity and security boundary

- Runner files are installed in `~/.local/share/cronos/actions-runner`; the service unit is installed in `~/.config/systemd/user/cronos-actions-runner.service`.
- The runner executes as the signed-in desktop user. Jobs can read and modify files accessible to that account. This is **not** a sandbox: `NoNewPrivileges=yes` prevents privilege-gaining execution paths but does not isolate the runner from the user's home directory or desktop session.
- GitHub warns that persistent self-hosted runners can be compromised by untrusted workflow code and recommends extreme caution when using them for public repositories. Cronos therefore has no `pull_request` or `pull_request_target` trigger, restricts the job to `main`, and sets the workflow token to `contents: read`. Manual dispatch is also restricted to `main`.
- Ordinary pushes run repository checks only. Live installer-state migration and desktop repair/acceptance require either the explicit boolean `workflow_dispatch` input `repair_live_desktop=true` or a trusted push to `main` whose commit message contains `[cronos-deploy]`. The deploy steps run only after syntax validation and the complete automated test suite succeed. They may update recognized Cronos-managed user files (with private backups), reload Hyprland, start user services, and write acceptance state.
- Keep repository write access limited to trusted maintainers. Anyone able to push executable workflow code to `main` can run code with the runner user's permissions. Do not store secrets, personal access tokens, private SSH keys, or other credentials in the runner account; do not treat the user service restrictions as a security boundary.
- The runner service uses `NoNewPrivileges=yes` and a private umask. Routine CI tests are expected to use temporary directories and mocks; they must not install packages, change disks, or alter the live desktop.
- The user service starts with the user's systemd session. It remains online while that user service manager is running; availability after logout depends on user lingering. Keep the desktop powered on and the user manager active while CI work is expected.
- Automated CLI tests are not a substitute for fresh-install, graphical-session, or AMD hardware acceptance.

Official guidance: [GitHub Actions secure use — hardening self-hosted runners](https://docs.github.com/en/actions/reference/security/secure-use#hardening-for-self-hosted-runners).

## CI behavior

- All jobs use `runs-on: [self-hosted, linux, x64, cronos-arch]`. No `ubuntu-latest`, `windows-latest`, `macos-latest`, or other GitHub-hosted runner is permitted.
- Pushes to `main` validate Bash/Python syntax and call `scripts/accept-cronos.sh --automated`, which executes the repository policy checks and every `tests/test-*.sh` regression test.
- Lua 5.4 and ShellCheck checks run when those tools are already installed on the runner. CI does not install packages to add optional lint tools; a logged skip is not equivalent to a successful Lua/ShellCheck lint run.
- PR workflows are intentionally disabled. Do not dispatch the workflow from a feature branch; the job condition rejects refs other than `main`.

## Repository branch controls

The GitHub API reported the default `main` branch as **unprotected** during the 2026-12-11 audit. This is a repository setting, not something controlled by the workflow file. Restrict repository write access to trusted maintainers and consider a branch-protection rule that prevents force pushes and deletion. GitHub documents these controls in [About protected branches](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches).

Do not require the current owner-machine workflow as a pull-request status check while PR workflows remain disabled: the check intentionally runs only after trusted pushes to `main`. Add PR status requirements only after a separate, appropriately isolated PR validation environment exists.

## Removal

To remove it, stop the service, unregister the runner from **Repository Settings → Actions → Runners**, then remove the runner directory and user service file. Do not remove the directory while the runner remains registered.
