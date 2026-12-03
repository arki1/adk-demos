#!/usr/bin/env bash
set -euo pipefail

# Test runner for adk-demos.
# Modes:
#   unit        Run offline syntax checks and unit tests (default; used by GitHub Actions CI).
#   e2e         Run live end-to-end agent smoke test via `adk run` against Vertex AI.
#   all         Run both unit and e2e tests (used by Cloud Build CD when _RUN_E2E=true).

MODE="${1:-unit}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

SYSTEM_PYTHON="$(command -v python3 || true)"

if [ -x "${ROOT_DIR}/.env/bin/python3" ]; then
    DEFAULT_AGENT_PYTHON="${ROOT_DIR}/.env/bin/python3"
    export PATH="${ROOT_DIR}/.env/bin:${PATH}"
else
    DEFAULT_AGENT_PYTHON="${SYSTEM_PYTHON}"
fi

AGENT_PYTHON="${AGENT_PYTHON:-${DEFAULT_AGENT_PYTHON}}"
FRONTEND_PYTHON="${FRONTEND_PYTHON:-}"
if [ -z "${FRONTEND_PYTHON}" ]; then
    if [ -x "${ROOT_DIR}/.venv-frontend/bin/python3" ]; then
        FRONTEND_PYTHON="${ROOT_DIR}/.venv-frontend/bin/python3"
    elif "${AGENT_PYTHON}" -c "import flask" >/dev/null 2>&1; then
        FRONTEND_PYTHON="${AGENT_PYTHON}"
    elif [ -n "${SYSTEM_PYTHON}" ] && "${SYSTEM_PYTHON}" -c "import flask" >/dev/null 2>&1; then
        FRONTEND_PYTHON="${SYSTEM_PYTHON}"
    else
        FRONTEND_PYTHON="${AGENT_PYTHON}"
    fi
fi

run_unit_tests() {
    echo "==> Running shell syntax checks..."
    bash -n "${ROOT_DIR}"/scripts/*.sh

    echo "==> Running Python bytecode compilation check..."
    "${AGENT_PYTHON}" -m compileall -q "${ROOT_DIR}/agents" "${ROOT_DIR}/cmd" "${ROOT_DIR}/tests"

    echo "==> Running agent & script unit tests (${AGENT_PYTHON})..."
    (cd "${ROOT_DIR}" && "${AGENT_PYTHON}" -m unittest -v tests/test_agent.py tests/test_scripts.py)

    echo "==> Running frontend unit tests (${FRONTEND_PYTHON})..."
    (cd "${ROOT_DIR}" && "${FRONTEND_PYTHON}" -m unittest -v tests/test_app.py)
}

run_e2e_test() {
    echo "==> Running live ADK agent smoke test..."
    local agents_dir="${ROOT_DIR}/agents"
    local prompt="Vamos criar um produto para o dia dos pais. O tema é um porta-lápis e porta-celular em formato de caixa de ferramentas na cor vemelha, sem personalização. Pode seguir sem aprovação adicional: estas configurações estão aprovadas.\nAprovado!\nexit"
    local output_file
    output_file="$(mktemp)"
    trap 'rm -f "${output_file}"' RETURN

    (
        cd "${agents_dir}"
        echo -e "${prompt}" | adk run --no_use_local_storage ./product_designer/ | tee "${output_file}"
    )

    if ! grep -q "Nome do Produto" "${output_file}"; then
        echo "Error: expected 'Nome do Produto' in E2E agent output." >&2
        exit 1
    fi
}

case "${MODE}" in
    unit)
        run_unit_tests
        ;;
    e2e|smoke)
        run_e2e_test
        ;;
    all)
        run_unit_tests
        run_e2e_test
        ;;
    *)
        echo "Unknown test mode: ${MODE}. Use: $0 [unit | e2e | all]" >&2
        exit 1
        ;;
esac
