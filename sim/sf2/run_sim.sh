#!/bin/sh
# Check the SF2 ROM loader and the first HyperRAM path with GHDL (VHDL-2008):
# byte packing, word addresses, 16/32-bit read assembly, one write per word.
set -e
cd "$(dirname "$0")"
F="--std=08 -frelaxed -Wno-hide -Wno-shared"
mkdir -p w/xpm
ghdl -a $F --workdir=w/xpm --work=xpm xpm_stub.vhd
ghdl -a $F --workdir=w -Pw/xpm ../../CORE/vhdl/sf2/sf2_loader.vhd ../../CORE/vhdl/sf2/sf2_hr_bridge.vhd tb_sf2_mem.vhd
ghdl -e $F --workdir=w -Pw/xpm tb_sf2_mem
ghdl -r $F --workdir=w -Pw/xpm tb_sf2_mem --ieee-asserts=disable

# SNES pad on a Trap Them adapter behind a 1 ms debouncer
ghdl -a $F --workdir=w ../../CORE/vhdl/sf2/sf2_snes_pad.vhd tb_sf2_snes.vhd
ghdl -e $F --workdir=w tb_sf2_snes
ghdl -r $F --workdir=w tb_sf2_snes
