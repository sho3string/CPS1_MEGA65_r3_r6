#!/bin/sh
# Simulate the SF2 HyperRAM test core with GHDL (needs GHDL 4, VHDL-2008).
# Usage: sim/run_sim.sh [extra ghdl -g generics...]   e.g.  sim/run_sim.sh -gG_BURST=1
set -e
cd "$(dirname "$0")"
W=work_ghdl
mkdir -p $W
F="--std=08 --workdir=$W -frelaxed -Wno-hide -Wno-shared"
ghdl -a $F ../M2M/QNICE/vhdl/tools.vhd \
           ../M2M/vhdl/av_pipeline/video_modes_pkg.vhd \
           ../CORE/vhdl/hrtest/top/globals.vhd \
           ../CORE/vhdl/hrtest/hrt_pkg.vhd \
           ../CORE/vhdl/hrtest/hrt_font_pkg.vhd \
           ../CORE/vhdl/hrtest/hrt_timing.vhd \
           ../CORE/vhdl/hrtest/hrt_gfx_gen.vhd \
           ../CORE/vhdl/hrtest/hrt_cpu_gen.vhd \
           ../CORE/vhdl/hrtest/hrt_mux.vhd \
           ../CORE/vhdl/hrtest/hrt_stats.vhd \
           ../CORE/vhdl/hrtest/hrt_readout.vhd \
           ../CORE/vhdl/hrtest/top/main.vhd \
           axi_fifo_sim.vhd \
           ../M2M/vhdl/memory/avm_fifo.vhd \
           hr_model.vhd \
           tb_hrtest.vhd
ghdl -e $F tb_hrtest
ghdl -r $F tb_hrtest "$@" --ieee-asserts=disable
