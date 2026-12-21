Street Fighter II: The World Warrior for MEGA65 (R3 to R6)
==========================================================

jotego's CPS1 core
([jtcores/cores/cps1](https://github.com/jotego/jtcores/tree/master/cores/cps1))
on the MEGA65, built with the MiSTer2MEGA65 framework (develop branch). It is
an FPGA core, not a software port.

The game runs from the MEGA65's HyperRAM only, so it works on the R3 and R3A
as well as on the R4 to R6. No SDRAM is needed.

Status: **Alpha V0.16**
-----------------------

- Plays on the R3 and the R6 with the keyboard.
- Graphics, sprites and sound work. The line glitches of the earlier builds are
  fixed (see [doc/bringup.md](doc/bringup.md) for the history).
- SNES pad support through a Trap Them adapter on the R4 to R6 is included but
  **not tested on real hardware yet**. Reports are welcome.
- It is an alpha: please report any graphics, sound or gameplay faults.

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

You need your own MAME `sf2` (World) ROM set. No ROMs are included.

1. Build the ROM files with one of the scripts in `tools/`. Put your `sf2.zip`
   next to the script, or give its path:
   - Windows: double-click `tools\sf2.bat`, or run `tools\sf2.bat path\to\sf2.zip`
     (it runs `sf2.ps1` with PowerShell).
   - Linux / macOS: `tools/sf2.sh sf2.zip` (needs perl, which these systems have).
   - Any system with Python 3: `python3 tools/build_sf2_roms.py sf2.zip arcade/sf2`.

   All three find the chips by CRC, so old and new MAME file names both work, and
   write the same `sf2_main.rom`, `sf2_gfx.rom`, `sf2_snd.rom`, `sf2_pcm.rom` and
   `sf2_cfg.rom` into an `arcade/sf2` folder.
2. Copy the `arcade/sf2` folder to the root of the SD card.
3. Optional, to keep the menu settings: create the settings file
   `/arcade/sf2/sf2cfg` with `M2M/tools/make_config.sh` (run it from
   `M2M/tools` with `auto`, or with size 50). Make a new one after updating
   from an older build, because the menu grew to 50 entries in V0.16.

Loading the 7.3 MB of ROMs takes a while at power-up.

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
