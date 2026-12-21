-- SNES pad on a Trap Them adapter: sf2_snes_pad against a pad model (two CD4021, as in
-- C64MEGA65 tb_joyports) behind a 1 ms debouncer like the one of the M2M framework.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sf2_snes is
end entity;

architecture sim of tb_sf2_snes is
   constant C_HZ   : natural := 1_000_000;           -- 1 MHz keeps the run short
   signal clk      : std_logic := '0';
   signal rst      : std_logic := '1';
   signal en       : std_logic := '0';
   signal latch_n, clock_n : std_logic;
   signal line_l   : std_logic := '1';                -- left line at the socket
   signal deb_l    : std_logic := '1';                -- after the debouncer
   signal btn_n    : std_logic_vector(11 downto 0);
   signal present  : std_logic;
   signal pad_n    : std_logic_vector(11 downto 0) := (others => '1');
   signal plugged  : boolean := true;
   signal done     : boolean := false;
begin
   clk <= not clk after 500 ns when not done;

   dut : entity work.sf2_snes_pad
      generic map (G_CLK_HZ => C_HZ)
      port map (clk_i => clk, rst_i => rst, enable_i => en, data_n_i => deb_l,
                latch_n_o => latch_n, clock_n_o => clock_n, buttons_n_o => btn_n, present_o => present);

   -- pad: latch high loads, rising clock edge shifts, a 0 comes in at the end
   p_pad : process
      variable sr : std_logic_vector(15 downto 0) := (others => '1');
      variable clk_q : std_logic := '1';
   begin
      wait on latch_n, clock_n, pad_n, plugged;
      if latch_n = '1' then
         sr := "1111" & pad_n;
      elsif clock_n = '1' and clk_q = '0' then
         sr := '0' & sr(15 downto 1);
      end if;
      clk_q := clock_n;
      if plugged then
         line_l <= transport sr(0) after 250 ns;
      else
         line_l <= '1';                              -- pull-up
      end if;
   end process;

   -- debouncer: takes the line once it has been stable for 1 ms
   p_deb : process (clk)
      variable cnt : natural := 0;
      variable last : std_logic := '1';
   begin
      if rising_edge(clk) then
         if line_l /= last then
            cnt := 0; last := line_l;
         elsif cnt < 1000 then
            cnt := cnt + 1;
         else
            deb_l <= last;
         end if;
      end if;
   end process;

   p_test : process
      procedure check(pat : std_logic_vector(11 downto 0); pl : boolean) is
      begin
         pad_n <= pat; plugged <= pl;
         wait for 45 ms;                             -- two full reads (about 20 ms each)
         if pl then
            assert present = '1' report "pad not detected" severity error;
            assert btn_n = pat report "buttons " & to_hstring(btn_n) & " expected " & to_hstring(pat) severity error;
         else
            assert present = '0' and btn_n = x"FFF" report "empty port must read released" severity error;
         end if;
      end procedure;
   begin
      wait for 10 us; rst <= '0';
      wait for 5 ms;
      assert latch_n = '1' and clock_n = '1' and btn_n = x"FFF" report "disabled: lines must be released" severity error;
      en <= '1';
      check(x"FFF", true);
      check(x"FFE", true);   -- B
      check(x"7FF", true);   -- R
      check(x"A5C", true);
      for i in 0 to 11 loop
         check(not std_logic_vector(shift_left(to_unsigned(1, 12), i)), true);
      end loop;
      check(x"000", false);  -- nothing plugged in
      en <= '0';
      wait for 10 us;
      assert latch_n = '1' and clock_n = '1' and btn_n = x"FFF" report "disabled: lines must be released" severity error;
      report "tb_sf2_snes done";
      done <= true;
      wait;
   end process;
end architecture;
