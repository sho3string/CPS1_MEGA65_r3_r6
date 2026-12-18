----------------------------------------------------------------------------------
-- SF2 (CPS1) on MEGA65: HyperRAM bandwidth test
--
-- Shared constants. All HyperRAM addresses in this test are 16-bit WORD addresses,
-- exactly as the framework's hr_core_* Avalon port expects them.
--
-- HyperRAM map (8 MB = 4 Mwords), the same map the real SF2 port would use:
--    0x000000 .. 0x07FFFF   ascal frame buffer (1 MB, RAMSIZE for VGA_DX x VGA_DY = 768 x 448)
--    0x080000 .. 0x37FFFF   CPS1 graphics ROM  (6 MB)
--    0x380000 .. 0x3FFFFF   68000 program ROM  (1 MB)
-- Z80 code and OKI samples would live in BRAM in the real port.
--
-- done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package hrt_pkg is

   constant C_HR_AW          : natural := 22;                  -- 4 Mwords

   constant C_GFX_BASE       : natural := 16#080000#;
   constant C_GFX_WORDS      : natural := 16#300000#;
   constant C_CPU_BASE       : natural := 16#380000#;
   constant C_CPU_WORDS      : natural := 16#080000#;
   constant C_FILL_FIRST     : natural := C_GFX_BASE;
   constant C_FILL_LAST      : natural := 16#3FFFFF#;          -- inclusive
   constant C_FILL_BURST     : natural := 128;                 -- words per fill burst

   -- Core clock: 48 MHz, CPS1 pixel clock = 48 / 6 = 8 MHz
   constant C_CLK_HZ         : natural := 48_000_000;
   constant C_PIX_DIV        : natural := 6;
   constant C_H_TOTAL        : natural := 512;                 -- pixels per line  -> 64 us
   constant C_V_TOTAL        : natural := 262;                 -- lines per frame  -> 59.64 Hz
   constant C_H_ACT_START    : natural := 64;
   constant C_H_ACT_END      : natural := 448;                 -- 384 visible pixels
   constant C_V_ACT_START    : natural := 16;
   constant C_V_ACT_END      : natural := 240;                 -- 224 visible lines
   constant C_LINE_CYCLES    : natural := C_H_TOTAL * C_PIX_DIV; -- 3072 core clocks = 64 us

   -- Expected content of every word that the fill engine writes
   function hrt_pattern(addr : unsigned(C_HR_AW-1 downto 0)) return std_logic_vector;

end package hrt_pkg;

package body hrt_pkg is

   function hrt_pattern(addr : unsigned(C_HR_AW-1 downto 0)) return std_logic_vector is
      variable r : unsigned(15 downto 0);
   begin
      r := addr(15 downto 0) xor (addr(21 downto 16) & "0000000000") xor x"5A3C";
      return std_logic_vector(r);
   end function hrt_pattern;

end package body hrt_pkg;
