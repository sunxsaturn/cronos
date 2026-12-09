# Package manifests

The manifests are intentionally not populated with unverified names yet. Populate them only after checking the current official Arch repository database and upstream requirements.

Each package entry must include:
- Exact package name.
- Official repository (for example, `core`, `extra`, or `multilib`) or an explicit Flatpak fallback.
- Required/optional status.
- Purpose and owning feature.
- Reason for Flatpak, if used.
- Verification date.

Rules:
- Never include an AUR package, AUR helper, or dependency that resolves through AUR.
- Never install a development/Git variant from AUR.
- Do not hard-code versions; Arch rolling-release packages change.
- Keep core, desktop, applications, audio, gaming and optional fallbacks logically separated.
- The installer must re-check source availability at runtime and fail closed if policy cannot be satisfied.
