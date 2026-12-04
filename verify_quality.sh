#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bash ./verify_quality.sh [--full]

  (no args)  Fast quality gate (7 steps: ruff, mypy --strict, radon CC < 10,
             pytest --cov >= 85%, traceability, matrix --check, docs-as-code).
  --full     Fast gate followed by isolated mutmut mutation testing on src/core/.
EOF
}

resolve_python() {
  if command -v python >/dev/null 2>&1; then
    command -v python
    return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    command -v python3
    return 0
  fi
  echo "Erro: nenhum interpretador Python ('python' ou 'python3') encontrado no PATH." >&2
  return 1
}

check_radon_complexity() {
  local python_bin="$1"
  local radon_output
  radon_output="$(radon cc -s src)"
  printf '%s\n' "$radon_output"

  "$python_bin" - "$radon_output" <<'PY'
import re
import sys

raw_output = sys.argv[1]
block_pattern = re.compile(r"\((\d+)\)\s*$")
violations: list[tuple[str, int]] = []
max_cc = 0
blocks_checked = 0

for line in raw_output.splitlines():
    stripped = line.strip()
    if not stripped:
        continue
    match = block_pattern.search(stripped)
    if match is None:
        continue
    score = int(match.group(1))
    blocks_checked += 1
    if score > max_cc:
        max_cc = score
    if score >= 10:
        violations.append((stripped, score))

if blocks_checked == 0:
    print("Erro: radon cc -s src não retornou blocos analisáveis.", file=sys.stderr)
    sys.exit(1)

if violations:
    print("Erro: complexidade ciclomática >= 10 detectada:", file=sys.stderr)
    for item, score in violations:
        print(f"  - ({score}) {item}", file=sys.stderr)
    sys.exit(1)

print(f"Radon CC OK: {blocks_checked} bloco(s) avaliado(s), máximo = {max_cc} (< 10).")
PY
}

run_mutation_stage() {
  local python_bin="$1"
  local mutmut_dir
  mutmut_dir="$(mktemp -d)"
  trap 'rm -rf "$mutmut_dir"' RETURN

  cp -R src tests scripts docs pyproject.toml verify_quality.sh README.md "$mutmut_dir/"
  cp -R "$mutmut_dir/src/core" "$mutmut_dir/core"
  cp -R "$mutmut_dir/src/adapters" "$mutmut_dir/adapters"

  "$python_bin" - "$mutmut_dir" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
import_re = re.compile(r"\b(from|import)\s+src\.(core|adapters)\b")

for subdir in ("core", "adapters", "tests"):
    for py_file in (root / subdir).rglob("*.py"):
        text = py_file.read_text(encoding="utf-8")
        updated = import_re.sub(r"\1 \2", text)
        if updated != text:
            py_file.write_text(updated, encoding="utf-8")

pyproject = root / "pyproject.toml"
pyproject.write_text(
    pyproject.read_text(encoding="utf-8")
    + '\n[tool.mutmut]\nsource_paths = ["core"]\n'
    + 'also_copy = ["adapters", "docs", "scripts", "src", "README.md", "verify_quality.sh"]\n'
    + 'pytest_add_cli_args_test_selection = ["tests"]\n',
    encoding="utf-8",
)
PY

  echo "==> [full] Executando mutmut em src/core/ (workspace isolado)"
  (
    cd "$mutmut_dir"
    KAIROS_MUTATION=1 mutmut run
    stats_json="$(mutmut export-cicd-stats)"
    "$python_bin" - "$stats_json" <<'PY'
import json
import sys

stats = json.loads(sys.argv[1])
killed = int(stats.get("killed", 0))
survived = int(stats.get("survived", 0))
timeout = int(stats.get("timeout", 0))
suspicious = int(stats.get("suspicious", 0))
total = killed + survived + timeout + suspicious
rate = (killed / total * 100.0) if total else 0.0
print(
    f"Mutmut summary: total={total}, killed={killed}, survived={survived}, "
    f"timeout={timeout}, suspicious={suspicious}, kill_rate={rate:.1f}%"
)
PY
  )
}

mode="fast"
if [[ $# -eq 1 && "$1" == "--full" ]]; then
  mode="full"
elif [[ $# -ne 0 ]]; then
  usage >&2
  exit 2
fi

PYTHON_BIN="$(resolve_python)"

echo "==> [1/7] ruff check src tests"
ruff check src tests

echo "==> [2/7] mypy --strict src"
mypy --strict src

echo "==> [3/7] radon cc -s src (< 10)"
check_radon_complexity "$PYTHON_BIN"

echo "==> [4/7] pytest --cov=src --cov-report=term-missing --cov-fail-under=85"
pytest --cov=src --cov-report=term-missing --cov-fail-under=85

echo "==> [5/7] validate_traceability.py"
"$PYTHON_BIN" scripts/validate_traceability.py --spec docs/especificacao-requisitos-funcionais.md --root .

echo "==> [6/7] generate_traceability_matrix.py --check"
"$PYTHON_BIN" scripts/generate_traceability_matrix.py --plan docs/testing/test-plan-29119.md --spec docs/especificacao-requisitos-funcionais.md --root . --check

echo "==> [7/7] validate_docs_as_code.py"
"$PYTHON_BIN" scripts/validate_docs_as_code.py --plan docs/testing/test-plan-29119.md --handoff docs/HANDOFF.md --root .

if [[ "$mode" == "full" ]]; then
  run_mutation_stage "$PYTHON_BIN"
fi

echo "==> Quality gate PASSED"
