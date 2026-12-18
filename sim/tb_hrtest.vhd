-- Testbench: SF2 HyperRAM test core (main.vhd) + avm_fifo + HyperRAM timing model.
-- Prints the counters after every frame and writes the last frame as a PPM picture.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library work;
use work.globals.all;
use work.hrt_pkg.all;

entity tb_hrtest is
   generic (
      G_BURST        : natural   := 0;       -- 1 = row bursts
      G_OBJ_SEL      : natural   := 20;      -- 0, 20, 40 or 64
      G_INFL         : natural   := 1;       -- reads in flight: 1, 2, 4 or 8
      G_MISS         : natural   := 0;       -- 68000 misses per line: 0, 4, 8 or 16
      G_REFILL       : natural   := 8;       -- 68000 refill words: 8 or 16
      G_RD_DELAY     : natural   := 0;       -- extra pipelined read latency in the model (100 MHz clocks)
      G_FRAMES       : natural   := 3;       -- measured frames after the fill
      G_OVERHEAD     : natural   := 11;
      G_ASCAL_PERIOD : natural   := 413;
      G_CORRUPT_EVERY : natural  := 0;
      G_PPM          : string    := "frame.ppm"
   );
end entity tb_hrtest;

architecture simulation of tb_hrtest is
   signal clk_main  : std_logic := '0';
   signal clk_hr    : std_logic := '0';
   signal rst_main  : std_logic := '1';
   signal rst_hr    : std_logic := '1';
   signal running   : boolean := true;
   signal osm       : std_logic_vector(255 downto 0) := (others => '0');

   signal ce, ce_ovl, hs, vs, hblank, vblank : std_logic;
   signal r, g, b   : std_logic_vector(7 downto 0);

   signal s_write, s_read, s_wait, s_rdv : std_logic;
   signal s_addr    : std_logic_vector(31 downto 0);
   signal s_wdata, s_rdata : std_logic_vector(15 downto 0);
   signal s_be      : std_logic_vector(1 downto 0);
   signal s_burst   : std_logic_vector(7 downto 0);
   signal m_write, m_read, m_wait, m_rdv : std_logic;
   signal m_addr    : std_logic_vector(31 downto 0);
   signal m_wdata, m_rdata : std_logic_vector(15 downto 0);
   signal m_be      : std_logic_vector(1 downto 0);
   signal m_burst   : std_logic_vector(7 downto 0);
   signal hr_err    : std_logic;
   signal busy      : natural;
   signal wr_errors : natural;
begin
   clk_main <= not clk_main after 10.416667 ns when running;   -- 48 MHz
   clk_hr   <= not clk_hr   after 5 ns       when running;     -- 100 MHz
   rst_main <= '0' after 200 ns;
   rst_hr   <= '0' after 200 ns;

   osm(C_MENU_READS_BURST)  <= '1' when G_BURST = 1 else '0';
   osm(C_MENU_READS_SINGLE) <= '0' when G_BURST = 1 else '1';
   osm(C_MENU_OBJ_0)  <= '1' when G_OBJ_SEL = 0  else '0';
   osm(C_MENU_OBJ_20) <= '1' when G_OBJ_SEL = 20 else '0';
   osm(C_MENU_OBJ_40) <= '1' when G_OBJ_SEL = 40 else '0';
   osm(C_MENU_OBJ_64) <= '1' when G_OBJ_SEL = 64 else '0';
   osm(C_MENU_INFL_1) <= '1' when G_INFL = 1 else '0';
   osm(C_MENU_INFL_2) <= '1' when G_INFL = 2 else '0';
   osm(C_MENU_INFL_4) <= '1' when G_INFL = 4 else '0';
   osm(C_MENU_INFL_8) <= '1' when G_INFL = 8 else '0';
   osm(C_MENU_MISS_0)  <= '1' when G_MISS = 0  else '0';
   osm(C_MENU_MISS_4)  <= '1' when G_MISS = 4  else '0';
   osm(C_MENU_MISS_8)  <= '1' when G_MISS = 8  else '0';
   osm(C_MENU_MISS_16) <= '1' when G_MISS = 16 else '0';
   osm(C_MENU_REFILL_8)  <= '1' when G_REFILL = 8  else '0';
   osm(C_MENU_REFILL_16) <= '1' when G_REFILL = 16 else '0';

   i_main : entity work.main
      generic map (G_VDNUM => 0)
      port map (
         clk_main_i => clk_main, reset_soft_i => rst_main, reset_hard_i => '0', pause_i => '0',
         clk_main_speed_i => CORE_CLK_SPEED,
         video_ce_o => ce, video_ce_ovl_o => ce_ovl, video_red_o => r, video_green_o => g, video_blue_o => b,
         video_vs_o => vs, video_hs_o => hs, video_hblank_o => hblank, video_vblank_o => vblank,
         audio_left_o => open, audio_right_o => open,
         kb_key_num_i => 0, kb_key_pressed_n_i => '1',
         joy_1_up_n_i => '1', joy_1_down_n_i => '1', joy_1_left_n_i => '1', joy_1_right_n_i => '1', joy_1_fire_n_i => '1',
         joy_2_up_n_i => '1', joy_2_down_n_i => '1', joy_2_left_n_i => '1', joy_2_right_n_i => '1', joy_2_fire_n_i => '1',
         pot1_x_i => x"00", pot1_y_i => x"00", pot2_x_i => x"00", pot2_y_i => x"00",
         osm_control_i => osm,
         hr_reset_i => rst_main,
         hr_write_o => s_write, hr_read_o => s_read, hr_address_o => s_addr, hr_writedata_o => s_wdata,
         hr_byteenable_o => s_be, hr_burstcount_o => s_burst, hr_readdata_i => s_rdata,
         hr_readdatavalid_i => s_rdv, hr_waitrequest_i => s_wait, hr_error_o => hr_err);

   i_avm_fifo : entity work.avm_fifo
      generic map (G_WR_DEPTH => 16, G_RD_DEPTH => 64, G_ADDRESS_SIZE => 32, G_DATA_SIZE => 16)
      port map (
         s_clk_i => clk_main, s_rst_i => rst_main,
         s_avm_waitrequest_o => s_wait, s_avm_write_i => s_write, s_avm_read_i => s_read,
         s_avm_address_i => s_addr, s_avm_writedata_i => s_wdata, s_avm_byteenable_i => s_be,
         s_avm_burstcount_i => s_burst, s_avm_readdata_o => s_rdata, s_avm_readdatavalid_o => s_rdv,
         m_clk_i => clk_hr, m_rst_i => rst_hr,
         m_avm_waitrequest_i => m_wait, m_avm_write_o => m_write, m_avm_read_o => m_read,
         m_avm_address_o => m_addr, m_avm_writedata_o => m_wdata, m_avm_byteenable_o => m_be,
         m_avm_burstcount_o => m_burst, m_avm_readdata_i => m_rdata, m_avm_readdatavalid_i => m_rdv);

   i_hr : entity work.hr_model
      generic map (G_OVERHEAD => G_OVERHEAD, G_ASCAL_PERIOD => G_ASCAL_PERIOD, G_CORRUPT_EVERY => G_CORRUPT_EVERY, G_RD_DELAY => G_RD_DELAY)
      port map (
         clk_i => clk_hr, rst_i => rst_hr, write_i => m_write, read_i => m_read, address_i => m_addr,
         writedata_i => m_wdata, burstcount_i => m_burst, readdata_o => m_rdata,
         readdatavalid_o => m_rdv, waitrequest_o => m_wait, busy_cycles_o => busy, write_errors_o => wr_errors);

   p_report : process
      alias fill_done is << signal .tb_hrtest.i_main.fill_done : std_logic >>;
      alias worst     is << signal .tb_hrtest.i_main.worst : unsigned(15 downto 0) >>;
      alias frame_max is << signal .tb_hrtest.i_main.frame_max : unsigned(15 downto 0) >>;
      alias late_cnt  is << signal .tb_hrtest.i_main.late_cnt : unsigned(15 downto 0) >>;
      alias err_cnt   is << signal .tb_hrtest.i_main.err_cnt : unsigned(15 downto 0) >>;
      alias wait_avg  is << signal .tb_hrtest.i_main.wait_avg : unsigned(15 downto 0) >>;
      alias wait_max  is << signal .tb_hrtest.i_main.wait_max : unsigned(15 downto 0) >>;
      alias cwait_avg is << signal .tb_hrtest.i_main.cwait_avg : unsigned(15 downto 0) >>;
      alias cwait_max is << signal .tb_hrtest.i_main.cwait_max : unsigned(15 downto 0) >>;
      alias frame_start is << signal .tb_hrtest.i_main.frame_start : std_logic >>;
      variable l : line;
      variable t0 : time;
   begin
      wait until fill_done = '1';
      write(l, string'("fill done at ") & time'image(now) & ", write errors " & integer'image(wr_errors));
      writeline(output, l);
      for f in 1 to G_FRAMES + 1 loop
         wait until rising_edge(clk_main) and frame_start = '1';
         wait until rising_edge(clk_main);
         wait until rising_edge(clk_main);
         write(l, string'("frame ") & integer'image(f) &
                  ": worst " & integer'image(to_integer(worst)) &
                  " clk (" & integer'image(to_integer(worst) * 100 / C_LINE_CYCLES) & "%)" &
                  ", frame max " & integer'image(to_integer(frame_max)) &
                  ", late " & integer'image(to_integer(late_cnt)) &
                  ", errors " & integer'image(to_integer(err_cnt)) &
                  ", wait avg " & integer'image(to_integer(wait_avg)) &
                  " max " & integer'image(to_integer(wait_max)) & " clk" &
                  ", 68k wait avg " & integer'image(to_integer(cwait_avg)) &
                  " max " & integer'image(to_integer(cwait_max)) & " clk");
         writeline(output, l);
      end loop;
      running <= false;
      wait;
   end process p_report;

   -- Write the last measured frame as a PPM (384 x 224)
   p_ppm : process
      alias frame_start is << signal .tb_hrtest.i_main.frame_start : std_logic >>;
      alias fill_done is << signal .tb_hrtest.i_main.fill_done : std_logic >>;
      type char_file is file of character;
      file f : char_file;
      variable n : natural := 0;
      constant C_HDR : string := "P6 384 224 255" & LF;
   begin
      wait until fill_done = '1';
      for i in 1 to G_FRAMES loop
         wait until rising_edge(clk_main) and frame_start = '1';
      end loop;
      -- frame_start is at the start of vblank: wait for the first visible pixel
      wait until rising_edge(clk_main) and ce = '1' and vblank = '0' and hblank = '0';
      file_open(f, G_PPM, write_mode);
      for c in C_HDR'range loop
         write(f, C_HDR(c));
      end loop;
      while n < 384 * 224 loop
         if ce = '1' and vblank = '0' and hblank = '0' then
            write(f, character'val(to_integer(unsigned(r))));
            write(f, character'val(to_integer(unsigned(g))));
            write(f, character'val(to_integer(unsigned(b))));
            n := n + 1;
         end if;
         wait until rising_edge(clk_main);
      end loop;
      file_close(f);
      wait;
   end process p_ppm;
end architecture simulation;
