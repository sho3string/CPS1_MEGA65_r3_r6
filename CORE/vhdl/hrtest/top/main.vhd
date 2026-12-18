----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Framework
--
-- SF2 (CPS1) on MEGA65: HyperRAM bandwidth test, stage 1
--
-- There is no CPS1 logic here yet. This core replays jtcps1's per-line graphics
-- ROM traffic against the framework's HyperRAM port while the HDMI scaler (ascal)
-- uses the same HyperRAM, and shows the measured line times on screen.
-- See doc/hyperram-test.md.
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
-- Test core done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.globals.all;
use work.video_modes_pkg.all;
use work.hrt_pkg.all;

entity main is
   generic (
      G_VDNUM                 : natural                     -- amount of virtual drives
   );
   port (
      clk_main_i              : in  std_logic;
      reset_soft_i            : in  std_logic;
      reset_hard_i            : in  std_logic;
      pause_i                 : in  std_logic;

      -- MiSTer core main clock speed:
      -- Make sure you pass very exact numbers here, because they are used for avoiding clock drift at derived clocks
      clk_main_speed_i        : in  natural;

      -- Video output (native 384x224)
      video_ce_o              : out std_logic;
      video_ce_ovl_o          : out std_logic;
      video_red_o             : out std_logic_vector(7 downto 0);
      video_green_o           : out std_logic_vector(7 downto 0);
      video_blue_o            : out std_logic_vector(7 downto 0);
      video_vs_o              : out std_logic;
      video_hs_o              : out std_logic;
      video_hblank_o          : out std_logic;
      video_vblank_o          : out std_logic;

      -- Audio output (Signed PCM)
      audio_left_o            : out signed(15 downto 0);
      audio_right_o           : out signed(15 downto 0);

      -- M2M Keyboard interface
      kb_key_num_i            : in  integer range 0 to 79;    -- cycles through all MEGA65 keys
      kb_key_pressed_n_i      : in  std_logic;                -- low active: debounced feedback: is kb_key_num_i pressed right now?

      -- MEGA65 joysticks and paddles/mouse/potentiometers
      joy_1_up_n_i            : in  std_logic;
      joy_1_down_n_i          : in  std_logic;
      joy_1_left_n_i          : in  std_logic;
      joy_1_right_n_i         : in  std_logic;
      joy_1_fire_n_i          : in  std_logic;

      joy_2_up_n_i            : in  std_logic;
      joy_2_down_n_i          : in  std_logic;
      joy_2_left_n_i          : in  std_logic;
      joy_2_right_n_i         : in  std_logic;
      joy_2_fire_n_i          : in  std_logic;

      pot1_x_i                : in  std_logic_vector(7 downto 0);
      pot1_y_i                : in  std_logic_vector(7 downto 0);
      pot2_x_i                : in  std_logic_vector(7 downto 0);
      pot2_y_i                : in  std_logic_vector(7 downto 0);

      -- On-Screen-Menu selections (core clock domain)
      osm_control_i           : in  std_logic_vector(255 downto 0);

      -- HyperRAM: Avalon master in the core clock domain (mega65.vhd adds the clock domain crossing)
      hr_reset_i              : in  std_logic;                      -- HyperRAM reset, synchronized to clk_main_i
      hr_write_o              : out std_logic;
      hr_read_o               : out std_logic;
      hr_address_o            : out std_logic_vector(31 downto 0);
      hr_writedata_o          : out std_logic_vector(15 downto 0);
      hr_byteenable_o         : out std_logic_vector( 1 downto 0);
      hr_burstcount_o         : out std_logic_vector( 7 downto 0);
      hr_readdata_i           : in  std_logic_vector(15 downto 0);
      hr_readdatavalid_i      : in  std_logic;
      hr_waitrequest_i        : in  std_logic;
      hr_error_o              : out std_logic                       -- a data word did not match (debug LED)
   );
end entity main;

architecture synthesis of main is

   signal reset       : std_logic;

   -- Menu settings
   signal burst       : std_logic;
   signal obj_tiles   : unsigned(6 downto 0);

   -- Timing
   signal ce_pix      : std_logic;
   signal ce_pix2     : std_logic;
   signal hcnt        : unsigned(8 downto 0);
   signal vcnt        : unsigned(8 downto 0);
   signal hblank      : std_logic;
   signal vblank      : std_logic;
   signal hs          : std_logic;
   signal vs          : std_logic;
   signal line_start  : std_logic;
   signal frame_start : std_logic;
   signal fetch       : std_logic;

   -- Graphics generator <-> mux
   signal fill_done   : std_logic;
   signal g_valid     : std_logic;
   signal g_ready     : std_logic;
   signal g_addr      : unsigned(C_HR_AW-1 downto 0);
   signal g_len       : unsigned(4 downto 0);
   signal g_rd_valid  : std_logic;
   signal rd_data     : std_logic_vector(15 downto 0);

   -- Results
   signal line_done   : std_logic;
   signal line_cycles : unsigned(15 downto 0);
   signal late        : std_logic;
   signal err         : std_logic;
   signal inflight    : unsigned(3 downto 0);
   signal misses      : unsigned(4 downto 0);
   signal refill      : unsigned(4 downto 0);
   signal c_valid     : std_logic;
   signal c_ready     : std_logic;
   signal c_addr      : unsigned(C_HR_AW-1 downto 0);
   signal c_len       : unsigned(4 downto 0);
   signal c_rd_valid  : std_logic;
   signal g_err       : std_logic;
   signal c_err       : std_logic;
   signal cwait_avg   : unsigned(15 downto 0);
   signal cwait_max   : unsigned(15 downto 0);
   signal wait_valid  : std_logic;
   signal wait_client : std_logic;
   signal wait_cycles : unsigned(15 downto 0);
   signal worst       : unsigned(15 downto 0);
   signal frame_max   : unsigned(15 downto 0);
   signal late_cnt    : unsigned(15 downto 0);
   signal err_cnt     : unsigned(15 downto 0);
   signal wait_avg    : unsigned(15 downto 0);
   signal wait_max    : unsigned(15 downto 0);
   signal hist_idx    : unsigned(5 downto 0);
   signal hist_height : unsigned(5 downto 0);

begin

   -- The framework resets the HyperRAM controller with every core reset, so the whole test
   -- starts over (fill, then measure) on a short or long press of the reset button.
   reset <= reset_soft_i or reset_hard_i or hr_reset_i;

   audio_left_o  <= (others => '0');
   audio_right_o <= (others => '0');

   -- Menu
   burst     <= osm_control_i(C_MENU_READS_BURST);
   obj_tiles <= to_unsigned( 0, 7) when osm_control_i(C_MENU_OBJ_0)  = '1' else
                to_unsigned(40, 7) when osm_control_i(C_MENU_OBJ_40) = '1' else
                to_unsigned(64, 7) when osm_control_i(C_MENU_OBJ_64) = '1' else
                to_unsigned(20, 7);
   inflight  <= to_unsigned(2, 4) when osm_control_i(C_MENU_INFL_2) = '1' else
                to_unsigned(4, 4) when osm_control_i(C_MENU_INFL_4) = '1' else
                to_unsigned(8, 4) when osm_control_i(C_MENU_INFL_8) = '1' else
                to_unsigned(1, 4);
   misses    <= to_unsigned( 0, 5) when osm_control_i(C_MENU_MISS_0)  = '1' else
                to_unsigned( 4, 5) when osm_control_i(C_MENU_MISS_4)  = '1' else
                to_unsigned(16, 5) when osm_control_i(C_MENU_MISS_16) = '1' else
                to_unsigned( 8, 5);
   refill    <= to_unsigned(16, 5) when osm_control_i(C_MENU_REFILL_16) = '1' else
                to_unsigned( 8, 5);

   i_timing : entity work.hrt_timing
      port map (
         clk_i         => clk_main_i,
         rst_i         => '0',
         ce_pix_o      => ce_pix,
         ce_pix2_o     => ce_pix2,
         hcnt_o        => hcnt,
         vcnt_o        => vcnt,
         hblank_o      => hblank,
         vblank_o      => vblank,
         hs_o          => hs,
         vs_o          => vs,
         line_start_o  => line_start,
         frame_start_o => frame_start,
         fetch_o       => fetch
      ); -- i_timing

   i_gfx_gen : entity work.hrt_gfx_gen
      port map (
         clk_i         => clk_main_i,
         rst_i         => reset,
         enable_i      => fill_done and not pause_i,
         burst_i       => burst,
         obj_tiles_i   => obj_tiles,
         line_start_i  => line_start,
         fetch_i       => fetch,
         req_valid_o   => g_valid,
         req_ready_i   => g_ready,
         req_addr_o    => g_addr,
         req_len_o     => g_len,
         rd_valid_i    => g_rd_valid,
         rd_data_i     => rd_data,
         line_done_o   => line_done,
         line_cycles_o => line_cycles,
         late_o        => late,
         err_o         => g_err,
         err_addr_o    => open,
         err_data_o    => open
      ); -- i_gfx_gen

   i_cpu_gen : entity work.hrt_cpu_gen
      port map (
         clk_i         => clk_main_i,
         rst_i         => reset,
         enable_i      => fill_done and not pause_i,
         misses_i      => misses,
         refill_i      => refill,
         req_valid_o   => c_valid,
         req_ready_i   => c_ready,
         req_addr_o    => c_addr,
         req_len_o     => c_len,
         rd_valid_i    => c_rd_valid,
         rd_data_i     => rd_data,
         err_o         => c_err,
         err_addr_o    => open,
         err_data_o    => open
      ); -- i_cpu_gen

   err <= g_err or c_err;

   i_mux : entity work.hrt_mux
      port map (
         clk_i                 => clk_main_i,
         rst_i                 => reset,
         fill_done_o           => fill_done,
         max_inflight_i        => inflight,
         c0_valid_i            => g_valid,
         c0_ready_o            => g_ready,
         c0_addr_i             => g_addr,
         c0_len_i              => g_len,
         c0_rd_valid_o         => g_rd_valid,
         c1_valid_i            => c_valid,
         c1_ready_o            => c_ready,
         c1_addr_i             => c_addr,
         c1_len_i              => c_len,
         c1_rd_valid_o         => c_rd_valid,
         rd_data_o             => rd_data,
         wait_valid_o          => wait_valid,
         wait_client_o         => wait_client,
         wait_cycles_o         => wait_cycles,
         m_avm_write_o         => hr_write_o,
         m_avm_read_o          => hr_read_o,
         m_avm_address_o       => hr_address_o,
         m_avm_writedata_o     => hr_writedata_o,
         m_avm_byteenable_o    => hr_byteenable_o,
         m_avm_burstcount_o    => hr_burstcount_o,
         m_avm_readdata_i      => hr_readdata_i,
         m_avm_readdatavalid_i => hr_readdatavalid_i,
         m_avm_waitrequest_i   => hr_waitrequest_i
      ); -- i_mux

   i_stats : entity work.hrt_stats
      port map (
         clk_i         => clk_main_i,
         rst_i         => reset or not fill_done,
         frame_start_i => frame_start,
         line_done_i   => line_done,
         line_cycles_i => line_cycles,
         late_i        => late,
         err_i         => err,
         wait_valid_i  => wait_valid,
         wait_client_i => wait_client,
         wait_cycles_i => wait_cycles,
         worst_o       => worst,
         frame_max_o   => frame_max,
         late_o        => late_cnt,
         errors_o      => err_cnt,
         wait_avg_o    => wait_avg,
         wait_max_o    => wait_max,
         cwait_avg_o   => cwait_avg,
         cwait_max_o   => cwait_max,
         hist_idx_i    => hist_idx,
         hist_height_o => hist_height
      ); -- i_stats

   hr_error_o <= '1' when err_cnt /= 0 else '0';

   i_readout : entity work.hrt_readout
      port map (
         clk_i         => clk_main_i,
         frame_start_i => frame_start,
         hcnt_i        => hcnt,
         vcnt_i        => vcnt,
         fill_done_i   => fill_done,
         burst_i       => burst,
         obj_tiles_i   => obj_tiles,
         inflight_i    => inflight,
         worst_i       => worst,
         frame_max_i   => frame_max,
         late_i        => late_cnt,
         errors_i      => err_cnt,
         wait_avg_i    => wait_avg,
         wait_max_i    => wait_max,
         cwait_avg_i   => cwait_avg,
         cwait_max_i   => cwait_max,
         misses_i      => misses,
         refill_i      => refill,
         hist_idx_o    => hist_idx,
         hist_height_i => hist_height,
         red_o         => video_red_o,
         green_o       => video_green_o,
         blue_o        => video_blue_o
      ); -- i_readout

   -- The readout is one pixel behind the counters: delay sync and blanking by one pixel
   p_sync : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         if ce_pix = '1' then
            video_hs_o     <= hs;
            video_vs_o     <= vs;
            video_hblank_o <= hblank;
            video_vblank_o <= vblank;
         end if;
      end if;
   end process p_sync;

   video_ce_o     <= ce_pix;
   video_ce_ovl_o <= ce_pix2;          -- OSM overlay runs at the scandoubled pixel rate (768 x 448)

end architecture synthesis;
