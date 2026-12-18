----------------------------------------------------------------------------------
-- SF2 HyperRAM test: counters
--
-- All counters run from the end of the fill until the next reset.
--    worst      longest line seen (core clocks), all time
--    frame_max  longest line of the previous frame
--    late       lines that were still busy when the next line started
--    errors     words that did not match the fill pattern
--    wait_avg   average graphics read wait over the last 4096 reads (core clocks)
--    wait_max   longest graphics read wait, all time
--    cwait_*    the same for the 68000 refills (average over the last 256)
--    hist       64 buckets of 1 us (48 core clocks); bucket 63 holds 63 us and above.
--               The readout shows them on a log scale: 2 pixels per power of two.
--
-- done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.hrt_pkg.all;

entity hrt_stats is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      frame_start_i  : in  std_logic;
      line_done_i    : in  std_logic;
      line_cycles_i  : in  unsigned(15 downto 0);
      late_i         : in  std_logic;
      err_i          : in  std_logic;
      wait_valid_i   : in  std_logic;
      wait_client_i  : in  std_logic;
      wait_cycles_i  : in  unsigned(15 downto 0);

      worst_o        : out unsigned(15 downto 0);
      frame_max_o    : out unsigned(15 downto 0);
      late_o         : out unsigned(15 downto 0);
      errors_o       : out unsigned(15 downto 0);
      wait_avg_o     : out unsigned(15 downto 0);
      wait_max_o     : out unsigned(15 downto 0);
      cwait_avg_o    : out unsigned(15 downto 0);
      cwait_max_o    : out unsigned(15 downto 0);

      -- Histogram read port for the readout: bar height in pixels (0 to 63)
      hist_idx_i     : in  unsigned(5 downto 0);
      hist_height_o  : out unsigned(5 downto 0)
   );
end entity hrt_stats;

architecture synthesis of hrt_stats is

   type hist_t is array (0 to 63) of unsigned(23 downto 0);
   signal hist      : hist_t := (others => (others => '0'));

   signal worst     : unsigned(15 downto 0);
   signal frame_cur : unsigned(15 downto 0);
   signal frame_max : unsigned(15 downto 0);
   signal late      : unsigned(15 downto 0);
   signal errors    : unsigned(15 downto 0);
   signal wait_sum  : unsigned(27 downto 0);
   signal wait_n    : unsigned(11 downto 0);
   signal wait_avg  : unsigned(15 downto 0);
   signal wait_max  : unsigned(15 downto 0);
   signal cwait_sum : unsigned(23 downto 0);
   signal cwait_n   : unsigned(7 downto 0);
   signal cwait_avg : unsigned(15 downto 0);
   signal cwait_max : unsigned(15 downto 0);

   -- Bucket = line time in whole microseconds: cycles / 48, as cycles * 1366 / 65536
   function bucket_of(c : unsigned(15 downto 0)) return natural is
      variable p : unsigned(31 downto 0);
   begin
      p := c * to_unsigned(1366, 16);
      if p(31 downto 16) > 63 then
         return 63;
      else
         return to_integer(p(21 downto 16));
      end if;
   end function bucket_of;

   -- Bar height: 2 pixels per power of two of the count, so one line shows and 16 M lines fill the bar (48 px)
   function height_of(v : unsigned(23 downto 0)) return unsigned is
   begin
      for i in 23 downto 0 loop
         if v(i) = '1' then
            return to_unsigned(2 * (i + 1), 6);
         end if;
      end loop;
      return to_unsigned(0, 6);
   end function height_of;

   function sat_inc(v : unsigned) return unsigned is
   begin
      if v = (v'range => '1') then
         return v;
      else
         return v + 1;
      end if;
   end function sat_inc;

begin

   worst_o     <= worst;
   frame_max_o <= frame_max;
   late_o      <= late;
   errors_o    <= errors;
   wait_avg_o  <= wait_avg;
   wait_max_o  <= wait_max;
   cwait_avg_o <= cwait_avg;
   cwait_max_o <= cwait_max;

   p_hist_read : process (clk_i)
   begin
      if rising_edge(clk_i) then
         hist_height_o <= height_of(hist(to_integer(hist_idx_i)));
      end if;
   end process p_hist_read;

   p_count : process (clk_i)
      variable b : natural range 0 to 63;
   begin
      if rising_edge(clk_i) then
         if line_done_i = '1' then
            b := bucket_of(line_cycles_i);
            hist(b) <= sat_inc(hist(b));
            if line_cycles_i > worst then
               worst <= line_cycles_i;
            end if;
            if line_cycles_i > frame_cur then
               frame_cur <= line_cycles_i;
            end if;
         end if;

         if frame_start_i = '1' then
            frame_max <= frame_cur;
            frame_cur <= (others => '0');
         end if;

         if late_i = '1' then
            late <= sat_inc(late);
         end if;
         if err_i = '1' then
            errors <= sat_inc(errors);
         end if;

         if wait_valid_i = '1' and wait_client_i = '0' then
            if wait_cycles_i > wait_max then
               wait_max <= wait_cycles_i;
            end if;
            if wait_n = x"FFF" then
               wait_avg <= resize(shift_right(wait_sum + wait_cycles_i, 12), 16);
               wait_sum <= (others => '0');
            else
               wait_sum <= wait_sum + wait_cycles_i;
            end if;
            wait_n <= wait_n + 1;
         end if;
         if wait_valid_i = '1' and wait_client_i = '1' then
            if wait_cycles_i > cwait_max then
               cwait_max <= wait_cycles_i;
            end if;
            if cwait_n = x"FF" then
               cwait_avg <= resize(shift_right(cwait_sum + wait_cycles_i, 8), 16);
               cwait_sum <= (others => '0');
            else
               cwait_sum <= cwait_sum + wait_cycles_i;
            end if;
            cwait_n <= cwait_n + 1;
         end if;

         if rst_i = '1' then
            hist      <= (others => (others => '0'));
            worst     <= (others => '0');
            frame_cur <= (others => '0');
            frame_max <= (others => '0');
            late      <= (others => '0');
            errors    <= (others => '0');
            wait_sum  <= (others => '0');
            wait_n    <= (others => '0');
            wait_avg  <= (others => '0');
            wait_max  <= (others => '0');
            cwait_sum <= (others => '0');
            cwait_n   <= (others => '0');
            cwait_avg <= (others => '0');
            cwait_max <= (others => '0');
         end if;
      end if;
   end process p_count;

end architecture synthesis;
