# AGENTS.md

## Agent skills

### Issue tracker

GitHub Issues using the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Standard 5-label triage vocabulary (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context (`GLOSSARY.md` and `docs/adr/` at the repo root). See `docs/agents/domain.md`.

## Quality gate

Run `bash ./verify_quality.sh` before every commit or PR. The 7-step fast gate checks `ruff check src tests`, `mypy --strict src`, `radon cc -s src` (`< 10`), `pytest --cov=src --cov-report=term-missing --cov-fail-under=85`, `scripts/validate_traceability.py`, `scripts/generate_traceability_matrix.py --check`, and `scripts/validate_docs_as_code.py`; any failure blocks the gate.

Run `bash ./verify_quality.sh --full` when the change touches `src/core/`; it runs the fast gate followed by isolated `mutmut` mutation testing on `src/core/` (`KAIROS_MUTATION=1`). On native Windows, run the fast gate in Git Bash and run `--full` in WSL2 or Linux/macOS.

Respect `GLOSSARY.md` and `docs/adr/` per `docs/agents/domain.md` before exploring or changing code, and align changes with ISO 5055, ISO 25010, and ISO/IEC/IEEE 29119.
