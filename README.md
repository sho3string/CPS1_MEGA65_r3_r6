Street Fighter II: The World Warrior for MEGA65 (R3 to R6)
==========================================================

Work in progress: a planned port of jotego's CPS1 core
([jtcores/cores/cps1](https://github.com/jotego/jtcores/tree/master/cores/cps1))
to the MEGA65 using the MiSTer2MEGA65 framework (develop branch), running from
HyperRAM only so that R3 and R3A owners are not left out.

Current state: **step 3, bring-up build (V0.4)**. jtcps1 runs inside the M2M
shell with a simple HyperRAM path (one read in flight, no 68000 cache), so the
graphics are expected to be incomplete. See [doc/bringup.md](doc/bringup.md).
The HyperRAM feasibility tests are in [doc/hyperram-test.md](doc/hyperram-test.md).

Building
--------

1. Put the MiSTer2MEGA65 develop framework into `M2M/` (from
   `M2M-develop-86de3aa.zip`, the same M2M as the Rastan port) and make sure the
   QNICE assembler `M2M/QNICE/assembler/qasm` is built.
2. Open `CORE/CORE-R3.xpr` (R3/R3A) or `CORE/CORE-R6.xpr` (R6) in Vivado 2022.2
   and generate the bitstream.

Build the ROM files with `tools/build_sf2_roms.py` from your MAME `sf2.zip` and
copy `arcade/sf2` to the SD card.

After changing the menu in `tools/gen_menu.py`, run `python3 tools/gen_menu.py`.

Credits
-------

- CPS1 core: Jose Tejada (jotego), GPL v3
- MiSTer2MEGA65: sy2002 and MJoergen, GPL v3
- MEGA65 port: sho3string
