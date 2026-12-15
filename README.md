[![sim](https://github.com/DevMSri/p1-hdl/actions/workflows/sim.yml/badge.svg)](https://github.com/DevMSri/p1-hdl/actions/workflows/sim.yml)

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
