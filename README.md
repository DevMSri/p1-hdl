# P1-HDL

FPGA development and hardware description language projects.

## Target hardware

- **Board:** Colorlight i9
- **FPGA:** Lattice ECP5 LFE5U-45F
- **Package:** CABGA381

## Project structure

| Directory | Description |
|---|---|
| `rtl/` | Verilog RTL designs |
| `tests/` | cocotb verification |
| `board/` | FPGA pin constraints |
| `host/` | Host-side utilities |
| `answers/` | Local VerilogEval solutions |

## FPGA build

Build the FPGA bitstream using:

```bash
./build.sh
```

The resulting bitstream is generated in `build/top.bit`.

## Simulation

Run the cocotb tests using Verilator:

```bash
pytest -v tests/
```

Run the tests using Icarus Verilog:

```bash
PATH="$VIRTUAL_ENV/bin:/usr/bin:/bin" SIM=icarus pytest -v tests/
```

## Continuous integration

GitHub Actions automatically runs Verilator linting and cocotb tests on pushes and pull requests. This keeps the project tested whenever new code is pushed.

### Setting up the workflow

Create the workflow file:

```bash
mkdir -p .github/workflows
nano .github/workflows/sim.yml
```

Paste the following:

```yaml
name: sim

on:
  push:
  pull_request:

permissions:
  contents: read

jobs:
  test:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout repository
        uses: actions/checkout@v7

      - name: Set up Python
        uses: actions/setup-python@v7
        with:
          python-version: "3.13"

      - name: Set up OSS CAD Suite
        uses: YosysHQ/setup-oss-cad-suite@v4
        with:
          github-token: ${{ secrets.GITHUB_TOKEN }}

      - name: Install Python dependencies
        run: |
          python -m pip install cocotb cocotbext-uart pytest pyserial hypothesis sortedcontainers

      - name: Lint blinky
        run: |
          verilator --lint-only -Wall \
            -Wno-DECLFILENAME \
            -Wno-PROCASSINIT \
            --top-module top rtl/blinky.v

      - name: Lint counter
        run: |
          verilator --lint-only -Wall \
            --top-module counter rtl/counter.v

      - name: Run cocotb tests
        run: |
          pytest -v tests/
```

### What the workflow does

1. Checks out the repository and sets up Python 3.13.
2. Installs the OSS CAD Suite (Verilator, Icarus Verilog, Yosys, etc.).
3. Installs the Python test dependencies (`cocotb`, `cocotbext-uart`, `pytest`, `pyserial`, `hypothesis`, `sortedcontainers`).
4. Lints `rtl/blinky.v` (top module `top`) and `rtl/counter.v` (top module `counter`) with Verilator.
5. Runs the cocotb test suite with `pytest -v tests/`.
