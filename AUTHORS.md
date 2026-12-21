Authors and credits
===================

Street Fighter II: The World Warrior for MEGA65 is built from other people's
open source work. Thank you to all of them.

MEGA65 port
-----------

- **sho3string**: MEGA65 port, testing on the R3 and R6 boards, releases.

Arcade core
-----------

- **Jose Tejada (jotego)**: the CPS1 core (jtcps1) and the JTFRAME framework it
  is built on, plus jt51 (YM2151 sound), jt6295 (OKI MSM6295 samples) and
  jteeprom. From [jtcores](https://github.com/jotego/jtcores), GPL v3.
- **Jorge Cwik**: fx68k, the cycle-accurate 68000 CPU core, GPL v3.
- **Daniel Wallner, MikeJ, Sorgelig and others**: T80, the Z80 CPU core used
  for the sound CPU (as included in JTFRAME).

MEGA65 framework
----------------

- **sy2002 and MJoergen**: [MiSTer2MEGA65](https://github.com/sy2002/MiSTer2MEGA65)
  (develop branch), the QNICE-based shell with the on-screen menu, SD card
  loader, HyperRAM controller and video/audio pipeline, GPL v3. sy2002 also
  suggested the Trap Them SNES pad support, based on the C64 for MEGA65 core.
- **TEMLIB**: ascal, the video scaler used by MiSTer2MEGA65.

MEGA65
------

- The [MEGA65 team](https://mega65.org) for the hardware.

The original game is (c) Capcom. No ROM files are included; you need your own
copy of the `sf2` ROM set.
