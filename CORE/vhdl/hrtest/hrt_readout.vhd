----------------------------------------------------------------------------------
-- SF2 HyperRAM test: on-screen readout (384 x 224)
--
-- Text rows (16 x 16 font, 24 columns) with the counters, refreshed once a frame,
-- and a line-time histogram at the bottom: one 6-pixel bar per microsecond,
-- log scale. Bars at 45 us (70 % of the 64 us line) and above are yellow, the
-- 63 us+ bar is magenta. A red border means at least one late line or data error.
--
-- The output is one pixel behind the counters; hrt_main delays the sync and
-- blanking signals by one pixel to match.
--
-- done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.hrt_pkg.all;
use work.hrt_font_pkg.all;

entity hrt_readout is
   port (
      clk_i          : in  std_logic;
      frame_start_i  : in  std_logic;
      hcnt_i         : in  unsigned(8 downto 0);
      vcnt_i         : in  unsigned(8 downto 0);

      fill_done_i    : in  std_logic;
      burst_i        : in  std_logic;
      obj_tiles_i    : in  unsigned(6 downto 0);
      inflight_i     : in  unsigned(3 downto 0);
      worst_i        : in  unsigned(15 downto 0);
      frame_max_i    : in  unsigned(15 downto 0);
      late_i         : in  unsigned(15 downto 0);
      errors_i       : in  unsigned(15 downto 0);
      wait_avg_i     : in  unsigned(15 downto 0);
      wait_max_i     : in  unsigned(15 downto 0);
      cwait_avg_i    : in  unsigned(15 downto 0);
      cwait_max_i    : in  unsigned(15 downto 0);
      misses_i       : in  unsigned(4 downto 0);
      refill_i       : in  unsigned(4 downto 0);

      hist_idx_o     : out unsigned(5 downto 0);
      hist_height_i  : in  unsigned(5 downto 0);

      red_o          : out std_logic_vector(7 downto 0);
      green_o        : out std_logic_vector(7 downto 0);
      blue_o         : out std_logic_vector(7 downto 0)
   );
end entity hrt_readout;

architecture synthesis of hrt_readout is

   constant C_COLS    : natural := 24;
   constant C_ROWS    : natural := 10;                    -- text rows; the histogram is below
   constant C_HIST_Y0 : natural := 168;
   constant C_MARGIN  : natural := 4;                    -- text inset from the top left corner

   subtype code_t is unsigned(5 downto 0);                -- ASCII - 32
   type screen_t is array (0 to C_ROWS * C_COLS - 1) of code_t;
   signal screen : screen_t := (others => (others => '0'));

   type digits_t is array (0 to 5) of natural range 0 to 9;   -- index 0 = ones

   -- Binary to decimal (double dabble), up to 6 digits
   function to_dec(v : unsigned) return digits_t is
      variable bcd : unsigned(23 downto 0) := (others => '0');
      variable r   : digits_t;
   begin
      for i in v'high downto v'low loop
         for d in 0 to 5 loop
            if bcd(4*d+3 downto 4*d) > 4 then
               bcd(4*d+3 downto 4*d) := bcd(4*d+3 downto 4*d) + 3;
            end if;
         end loop;
         bcd := bcd(22 downto 0) & v(i);
      end loop;
      for d in 0 to 5 loop
         r(d) := to_integer(bcd(4*d+3 downto 4*d));
      end loop;
      return r;
   end function to_dec;

   function ch(c : character) return code_t is
   begin
      return to_unsigned(character'pos(c) - 32, 6);
   end function ch;

   function dg(d : natural) return code_t is
   begin
      return to_unsigned(16 + d, 6);                      -- '0' is ASCII 48 = 32 + 16
   end function dg;

   -- Digit, or a space while all higher digits were zero (leading zero suppression)
   function dz(d : natural; lead : boolean) return code_t is
   begin
      if lead and d = 0 then
         return to_unsigned(0, 6);                        -- space
      else
         return to_unsigned(16 + d, 6);
      end if;
   end function dz;

   -- core clocks (48 MHz) to tenths of a microsecond, percent of 64 us, hundredths of a microsecond
   function us10(c : unsigned(15 downto 0)) return unsigned is
      variable p : unsigned(31 downto 0);
   begin
      p := c * to_unsigned(13653, 16);
      return p(31 downto 16);
   end function us10;

   function pct(c : unsigned(15 downto 0)) return unsigned is
      variable p : unsigned(31 downto 0);
   begin
      p := c * to_unsigned(2133, 16);
      return p(31 downto 16);
   end function pct;

   function us100(c : unsigned(15 downto 0)) return unsigned is
      variable p : unsigned(33 downto 0);
   begin
      p := c * to_unsigned(136533, 18);
      return p(33 downto 16);
   end function us100;

   -- Pipeline
   signal x, y        : natural range 0 to 511;
   signal in_area     : std_logic;
   signal p1_code     : code_t;
   signal p1_gx       : natural range 0 to 15;
   signal p1_gy       : natural range 0 to 15;
   signal p1_text     : std_logic;
   signal p1_hist     : std_logic;
   signal p1_bucket   : natural range 0 to 63;
   signal p1_bar_y    : natural range 0 to 63;
   signal p1_border   : std_logic;
   signal p1_area     : std_logic;
   signal p1_title    : std_logic;
   signal p2_font     : std_logic_vector(15 downto 0);
   signal p2_gx       : natural range 0 to 15;
   signal p2_text     : std_logic;
   signal p2_hist     : std_logic;
   signal p2_bucket   : natural range 0 to 63;
   signal p2_bar_y    : natural range 0 to 63;
   signal p2_border   : std_logic;
   signal p2_area     : std_logic;
   signal p2_title    : std_logic;
   signal alarm       : std_logic;
   signal frame_d     : std_logic_vector(1 downto 0) := "00";   -- hrt_stats updates frame_max on frame_start

begin

   ---------------------------------------------------------------------------------------------
   -- Text screen, rebuilt once a frame
   ---------------------------------------------------------------------------------------------

   p_screen : process (clk_i)
      variable s : screen_t;
      variable d : digits_t;

      procedure put(row, col : natural; str : string) is
      begin
         for i in str'range loop
            s(row * C_COLS + col + i - str'low) := ch(str(i));
         end loop;
      end procedure put;

      -- dddd.d (tenths)
      procedure put_us10(row, col : natural; v : unsigned) is
      begin
         d := to_dec(v);
         s(row*C_COLS+col+0) := dz(d(4), true);
         s(row*C_COLS+col+1) := dz(d(3), d(4) = 0);
         s(row*C_COLS+col+2) := dz(d(2), d(4) = 0 and d(3) = 0);
         s(row*C_COLS+col+3) := dg(d(1));
         s(row*C_COLS+col+4) := ch('.');  s(row*C_COLS+col+5) := dg(d(0));
      end procedure put_us10;

      -- ddd.dd (hundredths)
      procedure put_us100(row, col : natural; v : unsigned) is
      begin
         d := to_dec(v);
         s(row*C_COLS+col+0) := dz(d(4), true);
         s(row*C_COLS+col+1) := dz(d(3), d(4) = 0);
         s(row*C_COLS+col+2) := dg(d(2)); s(row*C_COLS+col+3) := ch('.');
         s(row*C_COLS+col+4) := dg(d(1)); s(row*C_COLS+col+5) := dg(d(0));
      end procedure put_us100;

      procedure put_int(row, col, n : natural; v : unsigned) is
         variable lead : boolean;
      begin
         d := to_dec(v);
         lead := true;
         for i in 0 to n-1 loop
            if i = n-1 then
               lead := false;
            end if;
            s(row*C_COLS+col+i) := dz(d(n-1-i), lead);
            if d(n-1-i) /= 0 then
               lead := false;
            end if;
         end loop;
      end procedure put_int;
   begin
      if rising_edge(clk_i) then
         frame_d <= frame_d(0) & frame_start_i;
         if frame_d(1) = '1' then
            s := (others => ch(' '));
            put(0, 0, "SF2 HYPERRAM TEST V0.3");
            if fill_done_i = '1' then
               put(1, 0, "68K MISS"); put_int(1, 9, 2, misses_i); put(1, 12, "X"); put_int(1, 14, 2, refill_i); put(1, 17, "WORDS");
            else
               put(1, 0, "FILLING HYPERRAM...");
            end if;
            put(2, 0, "WORST");  put_us10(2, 8, us10(worst_i));     put(2, 14, "US"); put_int(2, 18, 4, pct(worst_i));     put(2, 22, "%");
            put(3, 0, "FRAME");  put_us10(3, 8, us10(frame_max_i)); put(3, 14, "US"); put_int(3, 18, 4, pct(frame_max_i)); put(3, 22, "%");
            put(4, 0, "LATE LINES");  put_int(4, 16, 5, late_i);
            put(5, 0, "DATA ERRORS"); put_int(5, 16, 5, errors_i);
            put(6, 0, "GFX WAIT"); put_us100(6, 10, us100(wait_avg_i));  put_us100(6, 17, us100(wait_max_i));
            put(7, 0, "68K WAIT"); put_us100(7, 10, us100(cwait_avg_i)); put_us100(7, 17, us100(cwait_max_i));
            if burst_i = '1' then
               put(8, 0, "BURST");
            else
               put(8, 0, "SINGLE");
            end if;
            put(8, 8, "OBJ"); put_int(8, 12, 3, obj_tiles_i);
            put(8, 17, "FLT"); put_int(8, 22, 1, inflight_i);
            put(9, 0, "LINE TIME  1US/BAR  LOG");
            screen <= s;
            if late_i /= 0 or errors_i /= 0 then
               alarm <= '1';
            else
               alarm <= '0';
            end if;
         end if;
      end if;
   end process p_screen;

   ---------------------------------------------------------------------------------------------
   -- Pixel pipeline
   ---------------------------------------------------------------------------------------------

   x       <= to_integer(hcnt_i) - C_H_ACT_START when hcnt_i >= C_H_ACT_START else 511;
   y       <= to_integer(vcnt_i) - C_V_ACT_START when vcnt_i >= C_V_ACT_START else 511;
   in_area <= '1' when x < 384 and y < 224 else '0';

   -- Histogram bucket = x / 6, as x * 683 / 4096 (exact for x < 384)
   hist_idx_o <= to_unsigned(x * 683 / 4096, 6) when x < 384 else (others => '0');

   p_pipe : process (clk_i)
   begin
      if rising_edge(clk_i) then
         -- Stage 1: character code, glyph position, histogram bucket
         p1_area   <= in_area;
         p1_gx     <= (x - C_MARGIN) mod 16;
         p1_gy     <= (y - C_MARGIN) mod 16;
         p1_text   <= '0';
         p1_hist   <= '0';
         p1_title  <= '0';
         p1_border <= '0';
         if in_area = '1' then
            if y >= C_MARGIN and y < C_MARGIN + C_ROWS * 16 and x >= C_MARGIN and x < C_MARGIN + C_COLS * 16 then
               p1_text <= '1';
               p1_code <= screen(((y - C_MARGIN) / 16) * C_COLS + (x - C_MARGIN) / 16);
               if y < C_MARGIN + 16 then
                  p1_title <= '1';
               end if;
            elsif y >= C_HIST_Y0 then
               p1_hist   <= '1';
               p1_bucket <= x * 683 / 4096;
               p1_bar_y  <= 223 - y;
            end if;
            if x < 3 or x >= 381 or y < 3 or y >= 221 then
               p1_border <= '1';
            end if;
         end if;

         -- Stage 2: glyph row; the histogram height arrives from hrt_stats now
         p2_font   <= C_FONT(to_integer(p1_code) * 16 + p1_gy);
         p2_gx     <= p1_gx;
         p2_text   <= p1_text;
         p2_hist   <= p1_hist;
         p2_bucket <= p1_bucket;
         p2_bar_y  <= p1_bar_y;
         p2_border <= p1_border;
         p2_area   <= p1_area;
         p2_title  <= p1_title;

         -- Stage 3: colour
         red_o   <= x"10"; green_o <= x"10"; blue_o <= x"30";      -- background
         if p2_area = '0' then
            red_o <= x"00"; green_o <= x"00"; blue_o <= x"00";
         elsif p2_border = '1' and alarm = '1' then
            red_o <= x"FF"; green_o <= x"00"; blue_o <= x"00";
         elsif p2_text = '1' and p2_font(15 - p2_gx) = '1' then
            if p2_title = '1' then
               red_o <= x"40"; green_o <= x"E0"; blue_o <= x"FF";
            else
               red_o <= x"FF"; green_o <= x"FF"; blue_o <= x"FF";
            end if;
         elsif p2_hist = '1' then
            if p2_bar_y < to_integer(hist_height_i) then
               if p2_bucket = 63 then
                  red_o <= x"FF"; green_o <= x"40"; blue_o <= x"FF";     -- 63 us and above: magenta
               elsif p2_bucket >= 45 then
                  red_o <= x"FF"; green_o <= x"D0"; blue_o <= x"20";
               else
                  red_o <= x"30"; green_o <= x"E0"; blue_o <= x"50";
               end if;
            elsif p2_bucket = 45 and (p2_bar_y mod 4) < 2 then
               red_o <= x"80"; green_o <= x"80"; blue_o <= x"80";  -- 70 % marker
            end if;
         end if;
      end if;
   end process p_pipe;

end architecture synthesis;
