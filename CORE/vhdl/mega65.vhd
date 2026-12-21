----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Framework
--
-- MEGA65 main file that contains the whole machine
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.globals.all;
use work.types_pkg.all;
use work.video_modes_pkg.all;

library xpm;
use xpm.vcomponents.all;

entity MEGA65_Core is
generic (
   G_BOARD : string                                         -- Which platform are we running on.
);
port (
   --------------------------------------------------------------------------------------------------------
   -- QNICE Clock Domain
   --------------------------------------------------------------------------------------------------------

   -- Get QNICE clock from the framework: for the vdrives as well as for RAMs and ROMs
   qnice_clk_i             : in  std_logic;
   qnice_rst_i             : in  std_logic;

   -- Video and audio mode control
   qnice_dvi_o             : out std_logic;              -- 0=HDMI (with sound), 1=DVI (no sound)
   qnice_video_mode_o      : out video_mode_type;        -- Defined in video_modes_pkg.vhd
   qnice_osm_cfg_scaling_o : out std_logic_vector(8 downto 0);
   qnice_scandoubler_o     : out std_logic;              -- 0 = no scandoubler, 1 = scandoubler
   qnice_audio_mute_o      : out std_logic;
   qnice_audio_filter_o    : out std_logic;
   qnice_zoom_crop_o       : out std_logic;
   qnice_hdmi_view_size_o  : out std_logic_vector(1 downto 0) := (others => '0');
   qnice_ascal_mode_o      : out std_logic_vector(1 downto 0);
   qnice_ascal_polyphase_o : out std_logic;
   qnice_ascal_triplebuf_o : out std_logic;
   qnice_retro15kHz_o      : out std_logic;              -- 0 = normal frequency, 1 = retro 15 kHz frequency
   qnice_csync_o           : out std_logic;              -- 0 = normal HS/VS, 1 = Composite Sync  

   -- Flip joystick ports
   qnice_flip_joyports_o   : out std_logic;

   -- On-Screen-Menu selections
   qnice_osm_control_i     : in  std_logic_vector(255 downto 0);

   -- QNICE general purpose register
   qnice_gp_reg_i          : in  std_logic_vector(255 downto 0);

   -- Core-specific devices
   qnice_dev_id_i          : in  std_logic_vector(15 downto 0);
   qnice_dev_addr_i        : in  std_logic_vector(27 downto 0);
   qnice_dev_data_i        : in  std_logic_vector(15 downto 0);
   qnice_dev_data_o        : out std_logic_vector(15 downto 0);
   qnice_dev_ce_i          : in  std_logic;
   qnice_dev_we_i          : in  std_logic;
   qnice_dev_wait_o        : out std_logic;

   --------------------------------------------------------------------------------------------------------
   -- HyperRAM Clock Domain
   --------------------------------------------------------------------------------------------------------

   hr_clk_i                : in  std_logic;
   hr_rst_i                : in  std_logic;
   hr_core_write_o         : out std_logic;
   hr_core_read_o          : out std_logic;
   hr_core_address_o       : out std_logic_vector(31 downto 0);
   hr_core_writedata_o     : out std_logic_vector(15 downto 0);
   hr_core_byteenable_o    : out std_logic_vector( 1 downto 0);
   hr_core_burstcount_o    : out std_logic_vector( 7 downto 0);
   hr_core_readdata_i      : in  std_logic_vector(15 downto 0);
   hr_core_readdatavalid_i : in  std_logic;
   hr_core_waitrequest_i   : in  std_logic;
   hr_high_i               : in  std_logic;  -- Core is too fast
   hr_low_i                : in  std_logic;  -- Core is too slow

   --------------------------------------------------------------------------------------------------------
   -- Video Clock Domain
   --------------------------------------------------------------------------------------------------------

   video_clk_o             : out std_logic;
   video_rst_o             : out std_logic;
   video_ce_o              : out std_logic;
   video_ce_ovl_o          : out std_logic;
   video_red_o             : out std_logic_vector(7 downto 0);
   video_green_o           : out std_logic_vector(7 downto 0);
   video_blue_o            : out std_logic_vector(7 downto 0);
   video_vs_o              : out std_logic;
   video_hs_o              : out std_logic;
   video_hblank_o          : out std_logic;
   video_vblank_o          : out std_logic;

   --------------------------------------------------------------------------------------------------------
   -- Core Clock Domain
   --------------------------------------------------------------------------------------------------------

   clk_i                   : in  std_logic;              -- 100 MHz clock

   -- Share clock and reset with the framework
   main_clk_o              : out std_logic;              -- CORE's 54 MHz clock
   main_rst_o              : out std_logic;              -- CORE's reset, synchronized

   -- M2M's reset manager provides 2 signals:
   --    m2m:   Reset the whole machine: Core and Framework
   --    core:  Only reset the core
   main_reset_m2m_i        : in  std_logic;
   main_reset_core_i       : in  std_logic;

   main_pause_core_i       : in  std_logic;

   -- On-Screen-Menu selections
   main_osm_control_i      : in  std_logic_vector(255 downto 0);

   -- QNICE general purpose register converted to main clock domain
   main_qnice_gp_reg_i     : in  std_logic_vector(255 downto 0);

   -- Audio output (Signed PCM)
   main_audio_left_o       : out signed(15 downto 0);
   main_audio_right_o      : out signed(15 downto 0);

   -- M2M Keyboard interface (incl. power led and drive led)
   main_kb_key_num_i       : in  integer range 0 to 79;  -- cycles through all MEGA65 keys
   main_kb_key_pressed_n_i : in  std_logic;              -- low active: debounced feedback: is kb_key_num_i pressed right now?
   main_power_led_o        : out std_logic;
   main_power_led_col_o    : out std_logic_vector(23 downto 0);
   main_drive_led_o        : out std_logic;
   main_drive_led_col_o    : out std_logic_vector(23 downto 0);

   -- Joysticks and paddles input
   main_joy_1_up_n_i       : in  std_logic;
   main_joy_1_down_n_i     : in  std_logic;
   main_joy_1_left_n_i     : in  std_logic;
   main_joy_1_right_n_i    : in  std_logic;
   main_joy_1_fire_n_i     : in  std_logic;
   main_joy_1_up_n_o       : out std_logic;
   main_joy_1_down_n_o     : out std_logic;
   main_joy_1_left_n_o     : out std_logic;
   main_joy_1_right_n_o    : out std_logic;
   main_joy_1_fire_n_o     : out std_logic;
   main_joy_2_up_n_i       : in  std_logic;
   main_joy_2_down_n_i     : in  std_logic;
   main_joy_2_left_n_i     : in  std_logic;
   main_joy_2_right_n_i    : in  std_logic;
   main_joy_2_fire_n_i     : in  std_logic;
   main_joy_2_up_n_o       : out std_logic;
   main_joy_2_down_n_o     : out std_logic;
   main_joy_2_left_n_o     : out std_logic;
   main_joy_2_right_n_o    : out std_logic;
   main_joy_2_fire_n_o     : out std_logic;

   main_pot1_x_i           : in  std_logic_vector(7 downto 0);
   main_pot1_y_i           : in  std_logic_vector(7 downto 0);
   main_pot2_x_i           : in  std_logic_vector(7 downto 0);
   main_pot2_y_i           : in  std_logic_vector(7 downto 0);
   main_rtc_i              : in  std_logic_vector(64 downto 0);

   -- CBM-488/IEC serial port
   iec_reset_n_o           : out std_logic;
   iec_atn_n_o             : out std_logic;
   iec_clk_en_o            : out std_logic;
   iec_clk_n_i             : in  std_logic;
   iec_clk_n_o             : out std_logic;
   iec_data_en_o           : out std_logic;
   iec_data_n_i            : in  std_logic;
   iec_data_n_o            : out std_logic;
   iec_srq_en_o            : out std_logic;
   iec_srq_n_i             : in  std_logic;
   iec_srq_n_o             : out std_logic;

   -- C64 Expansion Port (aka Cartridge Port)
   cart_en_o               : out std_logic;  -- Enable port, active high
   cart_phi2_o             : out std_logic;
   cart_dotclock_o         : out std_logic;
   cart_dma_i              : in  std_logic;
   cart_reset_oe_o         : out std_logic;
   cart_reset_i            : in  std_logic;
   cart_reset_o            : out std_logic;
   cart_game_oe_o          : out std_logic;
   cart_game_i             : in  std_logic;
   cart_game_o             : out std_logic;
   cart_exrom_oe_o         : out std_logic;
   cart_exrom_i            : in  std_logic;
   cart_exrom_o            : out std_logic;
   cart_nmi_oe_o           : out std_logic;
   cart_nmi_i              : in  std_logic;
   cart_nmi_o              : out std_logic;
   cart_irq_oe_o           : out std_logic;
   cart_irq_i              : in  std_logic;
   cart_irq_o              : out std_logic;
   cart_roml_oe_o          : out std_logic;
   cart_roml_i             : in  std_logic;
   cart_roml_o             : out std_logic;
   cart_romh_oe_o          : out std_logic;
   cart_romh_i             : in  std_logic;
   cart_romh_o             : out std_logic;
   cart_ctrl_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_ba_i               : in  std_logic;
   cart_rw_i               : in  std_logic;
   cart_io1_i              : in  std_logic;
   cart_io2_i              : in  std_logic;
   cart_ba_o               : out std_logic;
   cart_rw_o               : out std_logic;
   cart_io1_o              : out std_logic;
   cart_io2_o              : out std_logic;
   cart_addr_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_a_i                : in  unsigned(15 downto 0);
   cart_a_o                : out unsigned(15 downto 0);
   cart_data_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_d_i                : in  unsigned( 7 downto 0);
   cart_d_o                : out unsigned( 7 downto 0)
);
end entity MEGA65_Core;

architecture synthesis of MEGA65_Core is

---------------------------------------------------------------------------------------------
-- Clocks and active high reset signals for each clock domain
---------------------------------------------------------------------------------------------

signal main_clk               : std_logic;               -- Core main clock (96 MHz)
signal main_clk48             : std_logic;               -- jtcps1 CPU/sound clock (48 MHz, same MMCM)
signal main_rst               : std_logic;

---------------------------------------------------------------------------------------------
-- main_clk (MiSTer core's clock)
---------------------------------------------------------------------------------------------

signal main_video_ce          : std_logic;
signal main_video_ce_ovl      : std_logic;
signal main_video_red         : std_logic_vector(7 downto 0);
signal main_video_green       : std_logic_vector(7 downto 0);
signal main_video_blue        : std_logic_vector(7 downto 0);
signal main_video_hs          : std_logic;
signal main_video_vs          : std_logic;
signal main_video_hblank      : std_logic;
signal main_video_vblank      : std_logic;

-- HyperRAM master of the core, core clock domain
signal main_hr_write          : std_logic;
signal main_hr_read           : std_logic;
signal main_hr_address        : std_logic_vector(31 downto 0);
signal main_hr_writedata      : std_logic_vector(15 downto 0);
signal main_hr_byteenable     : std_logic_vector( 1 downto 0);
signal main_hr_burstcount     : std_logic_vector( 7 downto 0);
signal main_hr_readdata       : std_logic_vector(15 downto 0);
signal main_hr_readdatavalid  : std_logic;
signal main_hr_waitrequest    : std_logic;
signal main_hr_rst            : std_logic;                -- hr_rst_i synchronized to main_clk

-- SNES pads (Trap Them adapter), index = physical socket
type snes_btn_t is array (1 to 2) of std_logic_vector(11 downto 0);
signal main_flip              : std_logic;
signal main_snes_en           : std_logic_vector(2 downto 1);
signal main_snes_dat          : std_logic_vector(1 to 2);
signal main_snes_latch_n      : std_logic_vector(1 to 2);
signal main_snes_clock_n      : std_logic_vector(1 to 2);
signal main_snes_btn_n        : snes_btn_t;
signal main_snes1_en          : std_logic;
signal main_snes2_en          : std_logic;
signal main_snes1_n           : std_logic_vector(11 downto 0);
signal main_snes2_n           : std_logic_vector(11 downto 0);

-- QNICE core devices (ROM download)
signal qnice_dn_main_wr        : std_logic;
signal qnice_dn_gfx_wr         : std_logic;
signal qnice_dn_snd_wr         : std_logic;
signal qnice_dn_pcm_wr         : std_logic;
signal qnice_dn_cfg_wr         : std_logic;
signal qnice_dn_wait           : std_logic;


begin

   -- Tristate all expansion port drivers that we can directly control
   -- @TODO: As soon as we support modules that can act as busmaster, we need to become more flexible here
   cart_ctrl_oe_o       <= '0';
   cart_addr_oe_o       <= '0';
   cart_data_oe_o       <= '0';

   -- Due to a bug in the R5/R6 boards, the cartridge port needs to be enabled for joystick port 2 to work
   cart_en_o            <= '1';

   cart_reset_oe_o      <= '0';
   cart_game_oe_o       <= '0';
   cart_exrom_oe_o      <= '0';
   cart_nmi_oe_o        <= '0';
   cart_irq_oe_o        <= '0';
   cart_roml_oe_o       <= '0';
   cart_romh_oe_o       <= '0';

   -- Default values for all signals
   cart_phi2_o          <= '0';
   cart_reset_o         <= '1';
   cart_dotclock_o      <= '0';
   cart_game_o          <= '1';
   cart_exrom_o         <= '1';
   cart_nmi_o           <= '1';
   cart_irq_o           <= '1';
   cart_roml_o          <= '0';
   cart_romh_o          <= '0';
   cart_ba_o            <= '0';
   cart_rw_o            <= '0';
   cart_io1_o           <= '0';
   cart_io2_o           <= '0';
   cart_a_o             <= (others => '0');
   cart_d_o             <= (others => '0');

   -- The IEC port is not used
   iec_reset_n_o        <= '1';
   iec_atn_n_o          <= '1';
   iec_clk_en_o         <= '0';
   iec_clk_n_o          <= '1';
   iec_data_en_o        <= '0';
   iec_data_n_o         <= '1';
   iec_srq_en_o         <= '0';
   iec_srq_n_o          <= '1';

   ---------------------------------------------------------------------------------------------
   -- SNES pads on "Trap Them" adapters (R4 to R6, menu option per physical port)
   -- The port outputs are open-drain drivers ('0' pulls low); R3 leaves them unconnected.
   -- Outputs go to the physical sockets, the debounced inputs come through the port switcher
   -- ("Flip joystick ports"), so the data line of socket 1 is joy_2 while flipped.
   ---------------------------------------------------------------------------------------------
   main_flip     <= main_osm_control_i(C_MENU_FLIP_JOYS);
   main_snes_en  <= main_osm_control_i(C_MENU_SNES2) & main_osm_control_i(C_MENU_SNES1);
   main_snes_dat(1) <= main_joy_1_left_n_i when main_flip = '0' else main_joy_2_left_n_i;
   main_snes_dat(2) <= main_joy_2_left_n_i when main_flip = '0' else main_joy_1_left_n_i;

   g_snes : for p in 1 to 2 generate
      i_snes : entity work.sf2_snes_pad
         port map (
            clk_i       => main_clk,
            rst_i       => main_rst,
            enable_i    => main_snes_en(p),
            data_n_i    => main_snes_dat(p),
            latch_n_o   => main_snes_latch_n(p),
            clock_n_o   => main_snes_clock_n(p),
            buttons_n_o => main_snes_btn_n(p),
            present_o   => open
         );
   end generate g_snes;

   -- latch on fire (pin 6), clock on right (pin 4), data on left (pin 3)
   main_joy_1_up_n_o    <= '1';
   main_joy_1_down_n_o  <= '1';
   main_joy_1_left_n_o  <= '1';
   main_joy_1_right_n_o <= main_snes_clock_n(1);
   main_joy_1_fire_n_o  <= main_snes_latch_n(1);
   main_joy_2_up_n_o    <= '1';
   main_joy_2_down_n_o  <= '1';
   main_joy_2_left_n_o  <= '1';
   main_joy_2_right_n_o <= main_snes_clock_n(2);
   main_joy_2_fire_n_o  <= main_snes_latch_n(2);

   -- player 1 plays on socket 1 (socket 2 while flipped)
   main_snes1_en <= main_snes_en(1)    when main_flip = '0' else main_snes_en(2);
   main_snes2_en <= main_snes_en(2)    when main_flip = '0' else main_snes_en(1);
   main_snes1_n  <= main_snes_btn_n(1) when main_flip = '0' else main_snes_btn_n(2);
   main_snes2_n  <= main_snes_btn_n(2) when main_flip = '0' else main_snes_btn_n(1);

   -- MMCME2_ADV clock generator: 96 MHz and 48 MHz
   clk_gen : entity work.clk
      port map (
         sys_clk_i         => clk_i,           -- expects 100 MHz
         main_clk_o        => main_clk,        -- CORE's 96 MHz clock
         main_clk48_o      => main_clk48,      -- jtcps1 clk48
         main_rst_o        => main_rst         -- CORE's reset, synchronized
      ); -- clk_gen

   main_clk_o  <= main_clk;
   main_rst_o  <= main_rst;
   video_clk_o <= main_clk;
   video_rst_o <= main_rst;

   ---------------------------------------------------------------------------------------------
   -- main_clk (MiSTer core's clock)
   ---------------------------------------------------------------------------------------------

   -- MEGA65's power led: By default, it is on and glows green when the MEGA65 is powered on.
   -- We switch it to blue when a long reset is detected and as long as the user keeps pressing the preset button
   main_power_led_o     <= '1';
   main_power_led_col_o <= x"0000FF" when main_reset_m2m_i else x"00FF00";

   -- Drive LED: not used by this core
   main_drive_led_o     <= '0';
   main_drive_led_col_o <= x"00FF00";

   -- main.vhd contains the actual MiSTer core
   i_main : entity work.main
      generic map (
         G_VDNUM              => C_VDNUM
      )
      port map (
         clk_main_i           => main_clk,
         clk48_i              => main_clk48,
         reset_soft_i         => main_reset_core_i,
         reset_hard_i         => main_reset_m2m_i,
         pause_i              => main_pause_core_i,

         clk_main_speed_i     => CORE_CLK_SPEED,

         -- Video output
         video_ce_o           => main_video_ce,
         video_ce_ovl_o       => main_video_ce_ovl,
         video_red_o          => main_video_red,
         video_green_o        => main_video_green,
         video_blue_o         => main_video_blue,
         video_vs_o           => main_video_vs,
         video_hs_o           => main_video_hs,
         video_hblank_o       => main_video_hblank,
         video_vblank_o       => main_video_vblank,

         -- audio output (pcm format, signed values)
         audio_left_o         => main_audio_left_o,
         audio_right_o        => main_audio_right_o,

         -- M2M Keyboard interface
         kb_key_num_i         => main_kb_key_num_i,
         kb_key_pressed_n_i   => main_kb_key_pressed_n_i,

         -- MEGA65 joysticks and paddles/mouse/potentiometers
         joy_1_up_n_i         => main_joy_1_up_n_i,
         joy_1_down_n_i       => main_joy_1_down_n_i,
         joy_1_left_n_i       => main_joy_1_left_n_i,
         joy_1_right_n_i      => main_joy_1_right_n_i,
         joy_1_fire_n_i       => main_joy_1_fire_n_i,

         joy_2_up_n_i         => main_joy_2_up_n_i,
         joy_2_down_n_i       => main_joy_2_down_n_i,
         joy_2_left_n_i       => main_joy_2_left_n_i,
         joy_2_right_n_i      => main_joy_2_right_n_i,
         joy_2_fire_n_i       => main_joy_2_fire_n_i,

         pot1_x_i             => main_pot1_x_i,
         pot1_y_i             => main_pot1_y_i,
         pot2_x_i             => main_pot2_x_i,
         pot2_y_i             => main_pot2_y_i,

         osm_control_i        => main_osm_control_i,

         -- SNES pads (Trap Them adapter), per player
         snes1_en_i           => main_snes1_en,
         snes1_n_i            => main_snes1_n,
         snes2_en_i           => main_snes2_en,
         snes2_n_i            => main_snes2_n,


         -- HyperRAM
         dn_clk_i             => qnice_clk_i,
         dn_rst_i             => qnice_rst_i,
         dn_addr_i            => qnice_dev_addr_i,
         dn_data_i            => qnice_dev_data_i(7 downto 0),
         dn_main_wr_i         => qnice_dn_main_wr,
         dn_gfx_wr_i          => qnice_dn_gfx_wr,
         dn_snd_wr_i          => qnice_dn_snd_wr,
         dn_pcm_wr_i          => qnice_dn_pcm_wr,
         dn_cfg_wr_i          => qnice_dn_cfg_wr,
         dn_wait_o            => qnice_dn_wait,

         hr_reset_i           => main_hr_rst,
         hr_write_o           => main_hr_write,
         hr_read_o            => main_hr_read,
         hr_address_o         => main_hr_address,
         hr_writedata_o       => main_hr_writedata,
         hr_byteenable_o      => main_hr_byteenable,
         hr_burstcount_o      => main_hr_burstcount,
         hr_readdata_i        => main_hr_readdata,
         hr_readdatavalid_i   => main_hr_readdatavalid,
         hr_waitrequest_i     => main_hr_waitrequest
      ); -- i_main

   -- Registered in the video clock domain
   p_video : process (main_clk)
   begin
      if rising_edge(main_clk) then
         video_ce_o     <= main_video_ce;
         video_ce_ovl_o <= main_video_ce_ovl;
         video_red_o    <= main_video_red;
         video_green_o  <= main_video_green;
         video_blue_o   <= main_video_blue;
         video_hs_o     <= main_video_hs;
         video_vs_o     <= main_video_vs;
         video_hblank_o <= main_video_hblank;
         video_vblank_o <= main_video_vblank;
      end if;
   end process p_video;

   ---------------------------------------------------------------------------------------------
   -- HyperRAM: clock domain crossing from the core clock to the HyperRAM clock
   ---------------------------------------------------------------------------------------------

   -- The framework resets the HyperRAM controller and arbiter with every core reset (reset button).
   -- Reset the core side of the Avalon path as well, so that no read command of the old session
   -- is left in the avm_fifo and served after the reset into a fill that expects other data.
   i_hr_rst_sync : xpm_cdc_async_rst
      generic map (
         RST_ACTIVE_HIGH => 1,
         DEST_SYNC_FF    => 4
      )
      port map (
         src_arst  => hr_rst_i,
         dest_clk  => main_clk,
         dest_arst => main_hr_rst
      ); -- i_hr_rst_sync

   i_avm_fifo : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         -- The read FIFO has no back-pressure (tready is ignored): it must hold a whole
         -- 16-word burst arriving at 100 MHz while the core drains it at 53 MHz.
         -- With 16 entries words can be lost, and each such miss then waits for the timeout.
         G_RD_DEPTH     => 64,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         s_clk_i               => main_clk,
         s_rst_i               => main_rst or main_hr_rst,
         s_avm_waitrequest_o   => main_hr_waitrequest,
         s_avm_write_i         => main_hr_write,
         s_avm_read_i          => main_hr_read,
         s_avm_address_i       => main_hr_address,
         s_avm_writedata_i     => main_hr_writedata,
         s_avm_byteenable_i    => main_hr_byteenable,
         s_avm_burstcount_i    => main_hr_burstcount,
         s_avm_readdata_o      => main_hr_readdata,
         s_avm_readdatavalid_o => main_hr_readdatavalid,
         m_clk_i               => hr_clk_i,
         m_rst_i               => hr_rst_i,
         m_avm_waitrequest_i   => hr_core_waitrequest_i,
         m_avm_write_o         => hr_core_write_o,
         m_avm_read_o          => hr_core_read_o,
         m_avm_address_o       => hr_core_address_o,
         m_avm_writedata_o     => hr_core_writedata_o,
         m_avm_byteenable_o    => hr_core_byteenable_o,
         m_avm_burstcount_o    => hr_core_burstcount_o,
         m_avm_readdata_i      => hr_core_readdata_i,
         m_avm_readdatavalid_i => hr_core_readdatavalid_i
      ); -- i_avm_fifo

   ---------------------------------------------------------------------------------------------
   -- Audio and video settings (QNICE clock domain)
   ---------------------------------------------------------------------------------------------

   qnice_video_mode_o <= C_VIDEO_SVGA_800_60   when qnice_osm_control_i(C_MENU_HDMI_800_60)    = '1' else
                         C_VIDEO_HDMI_720_5994 when qnice_osm_control_i(C_MENU_HDMI_720_5994)  = '1' else
                         C_VIDEO_HDMI_640_60   when qnice_osm_control_i(C_MENU_HDMI_640_60)    = '1' else
                         C_VIDEO_HDMI_5_4_50   when qnice_osm_control_i(C_MENU_HDMI_5_4_50)    = '1' else
                         C_VIDEO_HDMI_4_3_50   when qnice_osm_control_i(C_MENU_HDMI_4_3_50)    = '1' else
                         C_VIDEO_HDMI_16_9_60  when qnice_osm_control_i(C_MENU_HDMI_16_9_60)   = '1' else
                         C_VIDEO_HDMI_16_9_50;

   qnice_dvi_o                <= '0';                                         -- 0=HDMI (with sound), 1=DVI (no sound)
   qnice_audio_mute_o         <= '0';
   qnice_audio_filter_o       <= '0';                                         -- raw audio (globals.vhd has no SF2 filter values)
   qnice_zoom_crop_o          <= qnice_osm_control_i(C_MENU_HDMI_ZOOM);
   qnice_hdmi_view_size_o     <= (others => '0');

   -- Analog VGA: standard (scandoubled 31 kHz) or retro 15 kHz with HS/VS or composite sync
   qnice_retro15kHz_o         <= qnice_osm_control_i(C_MENU_VGA_15KHZHSVS) or qnice_osm_control_i(C_MENU_VGA_15KHZCS);
   qnice_csync_o              <= qnice_osm_control_i(C_MENU_VGA_15KHZCS);
   qnice_scandoubler_o        <= not (qnice_osm_control_i(C_MENU_VGA_15KHZHSVS) or qnice_osm_control_i(C_MENU_VGA_15KHZCS));
   qnice_osm_cfg_scaling_o    <= (others => '1');

   qnice_ascal_mode_o         <= "00";                                        -- nearest neighbour
   qnice_ascal_polyphase_o    <= qnice_osm_control_i(C_MENU_CRT_EMULATION);
   qnice_ascal_triplebuf_o    <= '0';

   qnice_flip_joyports_o      <= qnice_osm_control_i(C_MENU_FLIP_JOYS);

   ---------------------------------------------------------------------------------------------
   -- Core specific device handling (QNICE clock domain)
   ---------------------------------------------------------------------------------------------

   -- The Shell auto-loads the ROM files through these devices, one file byte per QNICE write
   -- (qnice_dev_addr_i is the byte offset within the file), see C_CRTROMS_AUTO in globals.vhd.
   core_specific_devices : process(all)
   begin
      -- make sure that this is x"EEEE" by default and avoid a register here by having this default value
      qnice_dev_data_o     <= x"EEEE";
      qnice_dev_wait_o     <= '0';
      qnice_dn_main_wr     <= '0';
      qnice_dn_gfx_wr      <= '0';
      qnice_dn_snd_wr      <= '0';
      qnice_dn_pcm_wr      <= '0';
      qnice_dn_cfg_wr      <= '0';

      case qnice_dev_id_i is

         when C_DEV_SF2_MAIN =>
            qnice_dn_main_wr <= qnice_dev_ce_i and qnice_dev_we_i;
            qnice_dev_wait_o <= qnice_dn_wait;

         when C_DEV_SF2_GFX =>
            qnice_dn_gfx_wr  <= qnice_dev_ce_i and qnice_dev_we_i;
            qnice_dev_wait_o <= qnice_dn_wait;

         when C_DEV_SF2_SND =>
            qnice_dn_snd_wr  <= qnice_dev_ce_i and qnice_dev_we_i;

         when C_DEV_SF2_PCM =>
            qnice_dn_pcm_wr  <= qnice_dev_ce_i and qnice_dev_we_i;

         when C_DEV_SF2_CFG =>
            qnice_dn_cfg_wr  <= qnice_dev_ce_i and qnice_dev_we_i;

         when others => null;
      end case;
   end process core_specific_devices;

end architecture synthesis;
