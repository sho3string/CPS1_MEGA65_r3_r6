Street Fighter II' Hyper Fighting for MEGA65 (R3 to R6)
=======================================================

jotego's CPS1 core
([jtcores/cores/cps1](https://github.com/jotego/jtcores/tree/master/cores/cps1))
on the MEGA65, built with the MiSTer2MEGA65 framework (develop branch). It is
an FPGA core, not a software port.

The game runs from the MEGA65's HyperRAM only, so it works on the R3 and R3A
as well as on the R4 to R6. No SDRAM is needed.

Status: **Alpha V0.1, not tried on hardware yet**
-------------------------------------------------

Based on the World Warrior core, Alpha V0.16, with the same core changes as
Champion Edition: 1.5 MB of 68000 program instead of 1 MB, the 68000 at 12 MHz,
and the CPS-B and mapper settings of these games (in the header file).

Controls
--------

| Action | Keyboard | Joystick | SNES pad (R4 to R6) |
|---|---|---|---|
| Move | Cursor keys | Directions | D-pad |
| Light / medium / heavy punch | A / S / D | | Y / X / L |
| Light / medium / heavy kick | Z / X / C | | B / A / R |
| Start 1P / 2P | 1 / 2 | | Start |
| Coin 1P / 2P | 5 / 6 | | Select |
| Service / pause | 9 / Caps Lock | | |
| On-screen menu | Help | | |

- The keyboard works on every board, together with a joystick or a pad.
- Joysticks give directions only. A classic joystick has one fire button and
  SF2 needs six, so the buttons are on the keyboard or the SNES pad.
- SNES pad: plug a Trap Them adapter into a joystick port and turn on
  "SNES pad port 1 (R4+)" or "SNES pad port 2 (R4+)" in the menu. The R3 has
  no drivers on its joystick lines, so it can't read these pads.
- "Flip joystick ports" in the menu swaps the joysticks and the SNES pads.

ROMs and SD card
----------------

You need your own MAME `sf2hf` (World 921209) or `sf2hfu` (USA 921209)
ROM set. No ROMs are included.

1. Build the ROM files with one of the scripts in `tools/`. Put your `sf2hf.zip`
   or `sf2hfu.zip` next to the script, or give its path. It must be a full set,
   with the graphics and sound chips in the same zip:
   - Windows: double-click `tools\sf2hf.bat`, or run
     `tools\sf2hf.bat C:\path\to\sf2hfu.zip` (it runs `sf2hf.ps1` with PowerShell).
   - Linux / macOS: `tools/sf2hf.sh sf2hfu.zip` (needs perl, which these systems have).
   - Any system with Python 3:
     `python3 tools/build_sf2ce_roms.py sf2hfu.zip arcade/sf2hf`.

   All three find the chips by CRC, and write the same `sf2hf_main.rom`,
   `sf2hf_gfx.rom`, `sf2hf_snd.rom`, `sf2hf_pcm.rom` and `sf2hf_cfg.rom` into an
   `arcade/sf2hf` folder. (`sf2.bat`, `sf2.ps1`, `sf2.sh` and `build_sf2_roms.py`
   are for World Warrior only.)
2. Copy the `arcade/sf2hf` folder to the root of the SD card.
3. Optional, to keep the menu settings: create the settings file
   `/arcade/sf2hf/sf2hfcfg` with `M2M/tools/make_config.sh` (run it from
   `M2M/tools` with `auto`, or with size 50).

Loading the 7.8 MB of ROMs takes a while at power-up.

Building
--------

1. Put the MiSTer2MEGA65 develop framework into `M2M/` (from
   `M2M-develop-86de3aa.zip`) and build the QNICE assembler
   `M2M/QNICE/assembler/qasm`.
2. Open `CORE/CORE-R3.xpr` (R3/R3A) or `CORE/CORE-R6.xpr` (R4 to R6) in
   Vivado 2022.2 and generate the bitstream.

After changing the menu in `tools/gen_menu.py`, run `python3 tools/gen_menu.py`.
Simulation: `sim/sf2/run_sim.sh` (GHDL).

Documents
---------

- [doc/bringup.md](doc/bringup.md): how the core is put together and the history of each build.
- [doc/hyperram-test.md](doc/hyperram-test.md): the HyperRAM bandwidth test that showed the R3 can do it.
- `Research/`: the design documents for the bandwidth test and the HyperRAM memory layer.

Credits
-------

See [AUTHORS.md](AUTHORS.md). The CPS1 core is by Jose Tejada (jotego);
MiSTer2MEGA65 is by sy2002 and MJoergen; the MEGA65 port is by sho3string.
Licensed under GPL v3, see [LICENSE](LICENSE).
