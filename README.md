
# Ghouls'n Ghosts for MEGA65 (R3 to R6)

Jotego's CPS1 core  
([jtcores/cores/cps1](https://github.com/jotego/jtcores/tree/master/cores/cps1))  
on the MEGA65, built with the MiSTer2MEGA65 framework (develop branch). It is an FPGA core, not a software port.

The game runs from the MEGA65's HyperRAM only, so it works on the R3 and R3A as well as on the R4 to R6. No SDRAM is needed.

**Status: Alpha V0.1**

## Status

- Plays on the R3 and the R6 with the keyboard.
- Graphics, sprites and sound work.
- SNES pad support through a Trap Them adapter on the R4 to R6 is included but **not tested on real hardware yet**. Reports are welcome. I have ordered a controller myself to verify that this works
- This is an alpha: please report any graphics, sound or gameplay faults.

## Controls

| Action | Keyboard | Joystick | SNES pad (R4 to R6) |
|---|---|---|---|
| Move | Cursor keys | Directions | D-pad |
| Attack | A | Fire 1 | Y |
| Jump | S | Fire 2 (POT) | X |
| Start 1P / 2P | 1 / 2 | | Start |
| Coin 1P / 2P | 5 / 6 | | Select |
| Service / pause | 9 / Caps Lock | | |
| On-screen menu | Help | | |

- The keyboard works on every board, together with a joystick or a pad.
- A joystick's first fire button handles Attack. The second button is supported through the POTX/POTY lines, with the axis and polarity selected in the on-screen menu.
- SNES pad: plug a Trap Them adapter into a joystick port and turn on "SNES pad port 1 (R4+)" or "SNES pad port 2 (R4+)" in the menu. The R3 has no drivers on its joystick lines, so it can't read these pads.
- "Flip joystick ports" in the menu swaps the joysticks and the SNES pads.

## ROMs and SD card

You need your own MAME `ghouls` (World) ROM set. No ROMs are included.

1. Build the ROM files with one of the scripts in `tools/`. Put your `ghouls.zip` next to the script, or give its path:
   - Windows: double-click `tools\ghouls.bat`, or run `tools\ghouls.bat path\to\ghouls.zip` (it runs `ghouls.ps1` with PowerShell).
   - Linux / macOS: `tools/ghouls.sh ghouls.zip` (needs Perl, which these systems have).
   - Any system with Python 3: `python3 tools/build_ghouls_roms.py ghouls.zip arcade/ghouls`.

   All three find the chips by CRC, so different MAME filenames work, and write the same `ghouls_main.rom`, `ghouls_gfx.rom`, `ghouls_snd.rom`, `ghouls_pcm.rom` and `ghouls_cfg.rom` into an `arcade/ghouls` folder.

2. Copy the `arcade/ghouls` folder to the root of the SD card.
3. Optional, to keep the menu settings: create the settings file `/arcade/ghouls/gngcfg` with `M2M/tools/make_config.sh` (run it from `M2M/tools` with `auto`, or with the appropriate menu size for this build), the release also contains the gngcfg file in `/arcade/ghouls/`

   
Loading the ROMs takes a while at power-up.

## Building

1. Put the MiSTer2MEGA65 develop framework into `M2M/` (from `M2M-develop-86de3aa.zip`) and build the QNICE assembler `M2M/QNICE/assembler/qasm`.
2. Open `CORE/CORE-R3.xpr` (R3/R3A) or `CORE/CORE-R6.xpr` (R4 to R6) in Vivado 2022.2 and generate the bitstream.

After changing the menu in `tools/gen_menu.py`, run `python3 tools/gen_menu.py`.

Simulation: `sim/ghouls/run_sim.sh` (GHDL).

## Documents

- `doc/bringup.md`: how the core is put together and the history of each build.
- `doc/hyperram-test.md`: the HyperRAM bandwidth test that showed the R3 can do it.
- `Research/`: the design documents for the bandwidth test and the HyperRAM memory layer.

## Credits

See `AUTHORS.md`. The CPS1 core is by Jose Tejada (jotego); MiSTer2MEGA65 is by sy2002 and MJoergen; the MEGA65 port is by sho3string.

Licensed under GPL v3, see `LICENSE`.
