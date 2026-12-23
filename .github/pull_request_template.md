## Summary

<!-- Describe what this PR changes and why. -->

## Target Edition

- [ ] `main` — FAME Hygrochron (Researcher UX)
- [ ] `classic` — FAME Hygrochron Classic (Windows-parity)
- [ ] Shared (`OneWireCore`, `docs/`, `.github/`)

## Verification

- [ ] `swift test` passes with `SimulatedDS1923Transport` (no destructive commands run against physical DS1923 hardware)
- [ ] `./scripts/bundle_app.sh` builds cleanly (if app UI or packaging changed)
- [ ] Documentation / `README.md` / `docs/ARCHITECTURE.md` updated if architecture or CLI/UI behavior changed
