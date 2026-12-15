import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, ReadOnly


@cocotb.test()
async def counts_and_wraps(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())

    dut.rst.value = 1
    await ClockCycles(dut.clk, 2)
    dut.rst.value = 0

    for expected in list(range(1, 16)) + [0, 1]:
        await RisingEdge(dut.clk)
        await ReadOnly()
        assert int(dut.q.value) == expected


def test_counter():
    from cocotb_tools.runner import get_runner

    root = Path(__file__).resolve().parents[1]
    r = get_runner(os.getenv("SIM", "verilator"))

    r.build(
        sources=[root / "rtl/counter.v"],
        hdl_toplevel="counter",
        always=True,
        timescale=("1ns", "1ps"),
    )

    r.test(
        hdl_toplevel="counter",
        test_module="test_counter",
    )
