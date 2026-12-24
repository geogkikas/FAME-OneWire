# Contributing to FAME OneWire

Thank you for contributing to **FAME OneWire** (`FAME-OneWire`).

## Branch Model

This repository maintains two parallel product branches:

- `main` (`v2.x`) — **FAME OneWire**: cross-platform Researcher UX (`macos/` Swift 6 + `windows/` C#/.NET 10).
- `classic` (`v1.x-classic`) — **FAME Hygrochron Classic**: 1:1 Windows OneWireViewer parity UI (macOS only).

Shared documentation, governance files (`.github/`, `CONTRIBUTING.md`, `LICENSE`, `docs/`), and core driver fixes should be kept in sync when applicable.

## Hardware Safety Rules

> [!CAUTION]
> **Never** run automated tests or unverified write commands against a physical iButton that holds active mission data.
> Always use `SimulatedThermochronTransport` for unit and integration tests.

## Development & Testing

```bash
# macOS unit tests (uses SimulatedThermochronTransport)
cd macos && swift test

# Build & package the macOS .app bundle into macos/build/
cd macos && ./scripts/bundle_app.sh

# Windows unit tests (uses SimulatedThermochronTransport)
dotnet test windows/FAMEOneWire.sln
```

## Release Tagging

Releases are published automatically via `.github/workflows/release.yml`:

- `vX.Y.Z` — Unified **macOS + Windows** GitHub Release (e.g., `v2.1.0`)
- `macos-vX.Y.Z` — **macOS-only** GitHub Release
- `windows-vX.Y.Z` — **Windows-only** GitHub Release
- `vX.Y.Z-classic` — **Classic** branch only (macOS)

## Commit Convention

We follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/):

- `feat(scope): ...` — new feature
- `fix(scope): ...` — bug fix
- `docs(scope): ...` — documentation only
- `refactor(scope): ...` — code restructuring without behavior change
- `test(scope): ...` — adding or updating tests
- `chore(scope): ...` — build, CI, or repo maintenance

## Pull Requests

1. Fork or branch from `main` (or `classic` for Classic-only changes).
2. Ensure `swift test` (in `macos/`) and `dotnet test windows/FAMEOneWire.sln` pass with zero errors.
3. Fill out `.github/pull_request_template.md` completely.
