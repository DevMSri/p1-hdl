#!/bin/bash

export PATH="$HOME/tools/oss-cad-suite/bin:$PATH"

set -e

mkdir -p build

echo "===== Step 1: Synthesis ====="

yosys -q -p "synth_ecp5 -top top -json build/top.json" rtl/blinky.v

echo "===== Step 2: Place and Route ====="

nextpnr-ecp5 --45k --package CABGA381 --speed 6 \
    --json build/top.json \
    --lpf board/i9_v72.lpf \
    --textcfg build/top.config

echo "===== Step 3: Bitstream Generation ====="

ecppack --compress build/top.config build/top.bit

echo "===== BUILD COMPLETE ====="

ls -lh build/top.bit
