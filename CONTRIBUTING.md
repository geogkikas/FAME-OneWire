# Contributing to FAME Hygrochron

Thank you for contributing to **FAME Hygrochron** (`OneWireViewer_MacOS`).

## Branch Model

This repository maintains two parallel product branches:

- `main` (`v2.x`) — **FAME Hygrochron**: streamlined macOS Researcher UX.
- `classic` (`v1.x-classic`) — **FAME Hygrochron Classic**: 1:1 Windows OneWireViewer parity UI.

Shared documentation, governance files (`.github/`, `CONTRIBUTING.md`, `LICENSE`, `docs/`), and core `OneWireCore` fixes should be kept in sync across both branches when applicable.

## Hardware Safety Rules

> [!CAUTION]
> **Never** run automated tests or unverified write commands against a physical DS1923 iButton that holds active mission data.
> Always use `SimulatedDS1923Transport` for unit and integration tests.

## Development & Testing

```bash
# Run unit tests (uses SimulatedDS1923Transport)
swift test

# Build & package the macOS .app bundle into build/
./scripts/bundle_app.sh
```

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
2. Ensure `swift test` passes with zero errors.
3. Fill out `.github/pull_request_template.md` completely.
