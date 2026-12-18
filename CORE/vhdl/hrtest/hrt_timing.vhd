----------------------------------------------------------------------------------
-- SF2 HyperRAM test: CPS1 video timing
--
-- 8 MHz pixel clock (clock enable 1 of 6 at 48 MHz), 512 x 262 total,
-- 384 x 224 visible: the same line period (64 us) and frame rate (59.64 Hz) as CPS1.
--
-- line_start_o pulses once per line, at the first clock of pixel 0, for every line.
-- fetch_o is high during the lines in which CPS1 fetches graphics for the next
-- visible line (the line before each of the 224 visible lines).
--
-- done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.hrt_pkg.all;

entity hrt_timing is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      ce_pix_o       : out std_logic;     -- 8 MHz
      ce_pix2_o      : out std_logic;     -- 16 MHz, for the scandoubled OSM overlay
      hcnt_o         : out unsigned(8 downto 0);
      vcnt_o         : out unsigned(8 downto 0);
      hblank_o       : out std_logic;
      vblank_o       : out std_logic;
      hs_o           : out std_logic;
      vs_o           : out std_logic;
      line_start_o   : out std_logic;
      frame_start_o  : out std_logic;     -- first clock of the first vblank line
      fetch_o        : out std_logic
   );
end entity hrt_timing;

architecture synthesis of hrt_timing is

   signal div  : natural range 0 to C_PIX_DIV-1 := 0;
   signal hcnt : natural range 0 to C_H_TOTAL-1 := 0;
   signal vcnt : natural range 0 to C_V_TOTAL-1 := 0;

begin

   p_count : process (clk_i)
   begin
      if rising_edge(clk_i) then
         line_start_o  <= '0';
         frame_start_o <= '0';

         if div = C_PIX_DIV-1 then
            div <= 0;
            if hcnt = C_H_TOTAL-1 then
               hcnt <= 0;
               line_start_o <= '1';
               if vcnt = C_V_TOTAL-1 then
                  vcnt <= 0;
               else
                  vcnt <= vcnt + 1;
               end if;
               if vcnt = C_V_ACT_END-1 then
                  frame_start_o <= '1';
               end if;
            else
               hcnt <= hcnt + 1;
            end if;
         else
            div <= div + 1;
         end if;

         if rst_i = '1' then
            div  <= 0;
            hcnt <= 0;
            vcnt <= 0;
         end if;
      end if;
   end process p_count;

   ce_pix_o  <= '1' when div = 0 else '0';
   ce_pix2_o <= '1' when div = 0 or div = C_PIX_DIV/2 else '0';

   hcnt_o    <= to_unsigned(hcnt, 9);
   vcnt_o    <= to_unsigned(vcnt, 9);
   hblank_o  <= '0' when hcnt >= C_H_ACT_START and hcnt < C_H_ACT_END else '1';
   vblank_o  <= '0' when vcnt >= C_V_ACT_START and vcnt < C_V_ACT_END else '1';
   hs_o      <= '1' when hcnt >= 472 and hcnt < 504 else '0';
   vs_o      <= '1' when vcnt >= 250 and vcnt < 253 else '0';

   -- Fetch during line v for visible line v+1
   fetch_o   <= '1' when vcnt >= C_V_ACT_START-1 and vcnt < C_V_ACT_END-1 else '0';

end architecture synthesis;
