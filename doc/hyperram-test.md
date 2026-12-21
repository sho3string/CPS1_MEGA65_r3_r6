# SF2 HyperRAM bandwidth test (stage 2)

This core answers one question on a real MEGA65 R3 before any porting work: can the
framework's single HyperRAM port feed jtcps1's Street Fighter II graphics fetches while
the HDMI scaler (ascal) uses the same HyperRAM?

There is no CPS1 logic in it. It replays jtcps1's per-line graphics ROM traffic and shows
the measured line times on screen.

## What it does

1. After every reset it writes a test pattern to HyperRAM from 1 MB to 8 MB
   (the graphics and 68000 regions; ascal's frame buffer is the first 1 MB). The screen
   shows `FILLING HYPERRAM...` for a fraction of a second.
2. Then, on each of the 224 lines before a visible line, it issues jtcps1's fetches for
   one line. With `Reads in flight: 1` there is one read in flight at a time, like one
   jtframe SDRAM slot. With 2, 4 or 8 the next reads are issued before the earlier ones
   return, so their round-trip latency overlaps:

   | Layer    | Tiles per line | Reads per tile (single) | Burst mode     |
   |----------|----------------|-------------------------|----------------|
   | Scroll 1 | 49 (8x8)       | 1 x 32 bit              | same           |
   | Scroll 2 | 25 (16x16)     | 2 x 32 bit, adjacent    | 1 x 64 bit     |
   | Scroll 3 | 13 (32x32)     | 4 x 32 bit, adjacent    | 1 x 128 bit    |
   | Objects  | 0/20/40/64     | 2 x 32 bit, adjacent    | 1 x 64 bit     |

   Tile codes are random, so the addresses are random within the graphics region.
3. At the same time a 68000 stand-in issues ROM cache misses (stage 2): each miss is
   one cache-line refill of 8 or 16 words at a random address in the 1 MB 68000 region,
   on every line including vertical blank. The CPU stalls until its refill returns, so it
   has at most one read in flight, and the mux serves it before the graphics fetches.
   The gap between misses is random (0.5x to 1.5x the mean).
4. Every word read back is checked against the pattern.

The core runs at 48 MHz (jtcps1's main clock) with an 8 MHz pixel clock, 512 x 262 total,
384 x 224 visible: the same 64 us line and 59.64 Hz frame as CPS1. The Avalon master goes
through `avm_fifo` into the framework's `hr_core_*` port, exactly as in the Rastan port,
so the clock domain crossing is part of every measured wait.

## Reading the screen

| Line          | Meaning                                                            |
|---------------|--------------------------------------------------------------------|
| WORST         | Longest line seen since the fill, in us and % of the 64 us line    |
| FRAME         | Longest line of the previous frame                                 |
| LATE LINES    | Lines still fetching when the next line started (the next line is skipped) |
| DATA ERRORS   | Words that did not match the pattern (the drive LED also turns red) |
| 68K MISS n X w WORDS | 68000 settings: misses per line, refill size               |
| GFX WAIT      | Graphics read wait: average over the last 4096 reads, then the longest (request to first word; with more than one read in flight it includes queueing behind earlier reads) |
| 68K WAIT      | 68000 refill wait: average over the last 256 refills, then the longest. Each us is about 10 stalled 68000 clocks |
| SINGLE/BURST, OBJ, FLT | Graphics settings (FLT = reads in flight)                 |

The histogram at the bottom has one bar per microsecond of line time, log scale.
Bars at 45 us (70 %) and above are yellow, the last bar (63 us and above) is magenta,
and the dashed line marks 45 us. A red border means at least one late line or data error.

Pass: WORST at 70 % or less, no late lines, no data errors, for 10 minutes.

## Settings

Help key, then:

- **Graphics reads**: `Single 32-bit` (jtcps1 as it is) or `Row bursts` (tile rows merged).
- **Object tiles**: 0, 20 (typical SF2 line), 40 or 64 (stress).
- **Reads in flight**: 1 (jtframe-like), 2, 4 (default) or 8.
- **68000 misses**: average cache misses per line, 0, 4, 8 (default) or 16.
- **68000 refill**: cache line size, 8 words (16 bytes, default) or 16 words.

From version 0.3 the defaults are the configuration that passed stage 1 (row bursts,
4 in flight, 20 objects) plus 8 misses of 8 words per line.
- **HDMI mode**: use 720p 60 Hz for the real numbers (the default).

The core pauses while the menu is open. After changing a setting, press the reset button
once to clear the counters, then read the numbers after a few seconds.

## Test runs

| Run | Reads  | Objects | What it shows |
|-----|--------|---------|---------------|
| 1   | Single | 0       | Baseline: scroll layers plus scaler |
| 2   | Single | 20      | Typical SF2 line with jtcps1's fetches as they are |
| 3   | Burst  | 20      | What burst-reading tile rows saves |
| 6   | Burst  | 64      | Sprite-heavy stress |

Repeat runs 2, 3 and 6 with `Reads in flight` at 4 and 8.

Stage 2 runs (row bursts, 4 in flight):

| Run | Objects | 68000 misses | Refill | What it shows |
|-----|---------|--------------|--------|---------------|
| 8   | 20      | 8            | 8      | Expected game load (the defaults) |
| 9   | 20      | 16           | 8      | Poor cache hit rate |
| 10  | 64      | 16           | 16     | Everything at once |

For each: WORST, LATE LINES and both WAIT lines.

## Results on the R3

| Version | Reads  | Objects | In flight | Worst line     | Avg wait | Late lines |
|---------|--------|---------|-----------|----------------|----------|------------|
| 0.1     | Single | 20      | 1         | 106.6 us, 166 % | 0.41 us | yes (65535) |
| 0.2     | Single | 20      | 1         | 106.3 us, 166 % | 0.43 us | yes (65535) |
| 0.2     | Single | 20      | 2         | 61.5 us, 96 %   | 0.47 us | 0 |
| 0.2     | Single | 20      | 4         | 53.2 us, 83 %   | 0.77 us | 0 |
| 0.2     | Single | 20      | 8         | 53.2 us, 83 %   | 1.56 us | 0 |
| 0.2     | Burst  | 20      | 4         | 38.0 us, 59 %   | 0.79 us | 0 |
| 0.2     | Burst  | 64      | 4         | 48.2 us, 75 %   | 0.83 us | 0 |

Conclusion of stage 1: the round trip is hideable with about 4 reads in flight; beyond
that the HyperRAM itself is the limit. Row bursts plus 4 in flight pass for a typical
line (59 %) and stay inside the line even at 64 object tiles (75 %, no late lines).
The real port needs a burst-reading, 4-deep graphics fetch path.

Stage 2 on the R3 (version 0.3, row bursts, 4 in flight, 68000 refills served first):

| Objects | Misses | Refill | Worst line    | Frame | Late | Gfx wait avg/max | 68000 wait avg/max |
|---------|--------|--------|---------------|-------|------|------------------|--------------------|
| 20      | 8      | 8      | 39.6 us, 62 % | 48 %  | 0    | 0.81 / 3.93 us   | 0.60 / 3.93 us     |
| 20      | 16     | 8      | 40.1 us, 62 % | 52 %  | 0    | 0.79 / 3.93 us   | 0.58 / 3.93 us     |
| 64      | 16     | 16     | 51.6 us, 80 % | 67 %  | 0    | 0.81 / 4.02 us   | 0.68 / 3.93 us     |

Conclusion of stage 2: HyperRAM-only is feasible on the R3. With the expected load the
worst line is 62 %, and even every stress setting at once finishes inside the line
(80 %, no late lines). A 68000 refill costs about 0.6 us (6 CPU clocks) on average,
about 4 us at worst, which jtframe's 68000 cycle recovery can absorb.

Each read cost about 0.5 us round trip on the R3 (0.41 us average wait), against 0.16 us
in the first model. The 191 serial reads of a line therefore take about 100 us. Most of
that is round-trip latency (clock crossing, arbiter, HyperRAM latency) that one read in
flight cannot hide; stage 1b tests whether several reads in flight hide it.

## Simulation

`sim/run_sim.sh` runs the core in GHDL 4 against `sim/hr_model.vhd`, a timing model of
the HyperRAM port: 11 clocks (110 ns) of command and latency overhead per transaction,
one 16-bit word per 10 ns, plus an ascal-like 128-byte burst every 4.13 us (about 18 %
of the port). It prints the counters after each frame and writes the last frame as a
PPM picture. Examples:

    sim/run_sim.sh                              # single reads, 20 objects
    sim/run_sim.sh -gG_BURST=1                  # row bursts
    sim/run_sim.sh -gG_OBJ_SEL=64               # 64 object tiles
    sim/run_sim.sh -gG_CORRUPT_EVERY=100000     # check that errors are caught
    sim/run_sim.sh -gG_INFL=4 -gG_RD_DELAY=23   # 4 in flight, model calibrated to the R3

Results with that model (they are only as good as the model; the R3 has the final word):

| Reads  | Objects | Worst line   | Late lines |
|--------|---------|--------------|------------|
| Single | 20      | 51.3 us, 80 % | 0         |
| Burst  | 20      | 32.6 us, 50 % | 0         |
| Burst  | 64      | 46.3 us, 72 % | 0         |
| Single | 64      | 74.2 us, 116 % | yes      |

So in the model, jtcps1's single 32-bit fetches miss the 70 % target and row bursts
are needed. The hardware run decides.

The R3 showed a much longer round trip than that model, so `G_RD_DELAY` adds pipelined
latency to the read data path (it does not keep the device busy). With
`G_RD_DELAY=23` (230 ns) the model gives 154 % for single reads, 20 objects, one in
flight, close to the R3's 157 to 166 %. Results with that calibrated model:

| Reads  | Objects | In flight | Worst line    | Late lines |
|--------|---------|-----------|---------------|------------|
| Single | 20      | 1         | 98.9 us, 154 % | yes       |
| Single | 20      | 2         | 51.9 us, 81 % | 0          |
| Single | 20      | 4         | 35.9 us, 56 % | 0          |
| Single | 20      | 8         | 35.9 us, 56 % | 0          |
| Single | 64      | 8         | 52.1 us, 81 % | 0          |
| Burst  | 64      | 4         | 31.7 us, 49 % | 0          |

Stage 2 with the same model (row bursts, 4 in flight, `G_RD_DELAY=23`):

| Objects | Misses | Refill | Worst line    | 68000 wait avg / max |
|---------|--------|--------|---------------|----------------------|
| 20      | 0      | -      | 22.6 us, 35 % | -                    |
| 20      | 4      | 8      | 23.3 us, 36 % | 0.52 / 1.44 us       |
| 20      | 8      | 8      | 23.5 us, 36 % | 0.52 / 1.48 us       |
| 20      | 16     | 8      | 24.1 us, 37 % | 0.54 / 1.48 us       |
| 20      | 8      | 16     | 23.8 us, 37 % | 0.52 / 1.44 us       |
| 64      | 8      | 8      | 32.9 us, 51 % | 0.56 / 1.48 us       |
| 64      | 16     | 16     | 34.8 us, 54 % | 0.54 / 1.46 us       |

The model is optimistic for bursts (35 % against 59 % measured on the R3 for row
bursts, 20 objects), so read the cost of the 68000 from the R3, not from these numbers.

If the R3 agrees, the latency is hideable: the real port needs a fetch path that keeps
about 4 reads in flight, and row bursts for sprite-heavy lines. If 4 in flight barely
helps on the R3, the time is spent inside the HyperRAM controller and bursts are the
only lever.

## Findings for the real port

- **ascal takes 1 MB of HyperRAM.** Its frame buffer size comes from `VGA_DX * VGA_DY * 3`
  rounded up to a power of two (`digital_pipeline.vhd`). For CPS1 scandoubled to 768 x 448
  that is 1 MB. With 1 MB of 68000 code and 6 MB of graphics in HyperRAM the 8 MB are
  exactly full, so the Z80 code (64 KB) and OKI samples (256 KB) must live in BRAM.
  Patching RAMSIZE to the real input size (384 x 224 x 3, 256 KB) would free 768 KB.
- **ROMs must be packed two bytes per word.** The Rastan port's loader stores one file byte
  per 16-bit HyperRAM word. SF2's 7 MB would need 14 MB that way.

## Outcome

The port followed these findings: ROMs packed two bytes per word, Z80 and OKI in
BRAM, row and tile bursts for graphics, a 68000 cache, and several reads in flight.
It boots and plays from HyperRAM alone on the R3 (Alpha V0.16). The test core's top
files are kept in `CORE/vhdl/hrtest/top/` and `sim/run_sim.sh` still runs its
testbench. See `bringup.md` for the port.

