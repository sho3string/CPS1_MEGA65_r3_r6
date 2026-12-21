----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Framework
--
-- Wrapper for the MiSTer core that runs exclusively in the core's clock domain
--
-- Street Fighter II (Capcom CPS1, 1991): Jotego's jtcps1 core
--
--   68000 program and graphics:          HyperRAM (sf2_hr_bridge.vhd, loaded by sf2_loader.vhd)
--   Work RAM, video RAM, Z80, OKI:       BRAM (jtcps1_m65.v)
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.globals.all;
use work.video_modes_pkg.all;

entity main is
   generic (
      G_VDNUM                 : natural                     -- amount of virtual drives
   );
   port (
      clk_main_i              : in  std_logic;                -- 96 MHz (jtcps1 clk)
      clk48_i                 : in  std_logic;                -- 48 MHz, same MMCM (jtcps1 clk48)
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

      -- ROM download from QNICE (QNICE clock domain): byte offset within the file
      dn_clk_i                : in  std_logic;
      dn_rst_i                : in  std_logic;
      dn_addr_i               : in  std_logic_vector(27 downto 0);
      dn_data_i               : in  std_logic_vector(7 downto 0);
      dn_main_wr_i            : in  std_logic;
      dn_gfx_wr_i             : in  std_logic;
      dn_snd_wr_i             : in  std_logic;
      dn_pcm_wr_i             : in  std_logic;
      dn_cfg_wr_i             : in  std_logic;
      dn_wait_o               : out std_logic;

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
      hr_waitrequest_i        : in  std_logic
   );
end entity main;

architecture synthesis of main is

-- Keyboard: low active, one bit per MEGA65 key number (see keyboard.vhd)
signal keyboard_n        : std_logic_vector(79 downto 0);

constant m65_1           : integer := 56; -- Player 1 start
constant m65_2           : integer := 59; -- Player 2 start
constant m65_5           : integer := 16; -- Coin 1
constant m65_6           : integer := 19; -- Coin 2
constant m65_9           : integer := 32; -- Service
constant m65_up_crsr     : integer := 73; -- Up
constant m65_vert_crsr   : integer := 7;  -- Down
constant m65_left_crsr   : integer := 74; -- Left
constant m65_horz_crsr   : integer := 2;  -- Right
constant m65_z           : integer := 12; -- Light kick
constant m65_x           : integer := 23; -- Medium kick
constant m65_c           : integer := 20; -- Heavy kick
constant m65_a           : integer := 10; -- Light punch
constant m65_s           : integer := 13; -- Medium punch
constant m65_d           : integer := 18; -- Heavy punch
constant m65_capslock    : integer := 72; -- Pause

signal reset             : std_logic;
signal rst96             : std_logic := '1';
signal rst48             : std_logic := '1';

-- Cabinet
signal cab_1p            : std_logic_vector(1 downto 0);
signal coin              : std_logic_vector(1 downto 0);
signal joystick1         : std_logic_vector(9 downto 0);
signal joystick2         : std_logic_vector(9 downto 0);
signal dsw_a             : std_logic_vector(7 downto 0);
signal dsw_b             : std_logic_vector(7 downto 0);
signal dsw_c             : std_logic_vector(7 downto 0);
signal fire2_1_n         : std_logic;
signal fire2_2_n         : std_logic;
-- POTX/POTY button 2: only trusted once the line has been seen high (something drives it)
-- index: 1 = port 1 POTX, 2 = port 2 POTX, 3 = port 1 POTY, 4 = port 2 POTY
signal pot_armed         : std_logic_vector(1 to 4) := "0000";
type pot_cnt_t is array (1 to 4) of unsigned(24 downto 0);
signal pot_low_cnt       : pot_cnt_t := (others => (others => '0'));

-- Video
signal pxl_cen           : std_logic;
signal pxl2_cen          : std_logic;
signal lhbl              : std_logic;
signal lvbl              : std_logic;

-- Audio (clk48 domain)
signal snd_left          : signed(15 downto 0);
signal snd_right         : signed(15 downto 0);

-- ROM buses (JTFRAME naming)
signal main_addr         : std_logic_vector(21 downto 1);
signal main_cs           : std_logic;
signal main_data         : std_logic_vector(15 downto 0);
signal main_ok           : std_logic;
signal obj_addr          : std_logic_vector(22 downto 2);
signal obj_data          : std_logic_vector(31 downto 0);
signal obj_ok            : std_logic;
signal scr_addr          : std_logic_vector(22 downto 2);
signal scr_cs            : std_logic;
signal scr_data          : std_logic_vector(31 downto 0);
signal scr_ok            : std_logic;
signal scr2_addr         : std_logic_vector(22 downto 2);
signal scr2_cs           : std_logic;
signal scr2_data         : std_logic_vector(31 downto 0);
signal scr2_ok           : std_logic;
signal scr3_addr         : std_logic_vector(22 downto 2);
signal scr3_cs           : std_logic;
signal scr3_data         : std_logic_vector(31 downto 0);
signal scr3_ok           : std_logic;

-- ROM loader into HyperRAM
signal ld_valid          : std_logic;
signal ld_addr           : std_logic_vector(21 downto 0);
signal ld_data           : std_logic_vector(15 downto 0);
signal ld_ready          : std_logic;

begin

   reset <= reset_soft_i or reset_hard_i;

   p_rst96 : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         rst96 <= reset;
      end if;
   end process p_rst96;

   p_rst48 : process (clk48_i)
   begin
      if rising_edge(clk48_i) then
         rst48 <= rst96;
      end if;
   end process p_rst48;

   ---------------------------------------------------------------------------------------------
   -- Inputs (all active low, JTFRAME convention)
   ---------------------------------------------------------------------------------------------

   -- Second fire button: MEGA65 joysticks have one button, so like in the other ports the
   -- paddle lines can act as button 2 (two-button pads). Pads differ in which line they use,
   -- so both POTX (pin 9) and POTY (pin 5) are accepted: pressed = the line reads below 128.
   -- An empty port also reads below 128, so each line only counts once it has been seen at
   -- 128 or above, and stops counting after it has stayed low for about 0.35 s.
   p_pot_buttons : process (clk_main_i)
      variable v : std_logic;
   begin
      if rising_edge(clk_main_i) then
         for i in 1 to 4 loop
            case i is
               when 1      => v := pot1_x_i(7);
               when 2      => v := pot2_x_i(7);
               when 3      => v := pot1_y_i(7);
               when others => v := pot2_y_i(7);
            end case;
            if v = '1' then
               pot_armed(i)   <= '1';
               pot_low_cnt(i) <= (others => '0');
            elsif pot_low_cnt(i)(24) = '1' then     -- 2^25 cycles = about 0.35 s at 96 MHz
               pot_armed(i)   <= '0';
            else
               pot_low_cnt(i) <= pot_low_cnt(i) + 1;
            end if;
         end loop;
      end if;
   end process p_pot_buttons;

   fire2_1_n <= '0' when (pot1_x_i(7) = '0' and pot_armed(1) = '1') or
                         (pot1_y_i(7) = '0' and pot_armed(3) = '1') else '1';
   fire2_2_n <= '0' when (pot2_x_i(7) = '0' and pot_armed(2) = '1') or
                         (pot2_y_i(7) = '0' and pot_armed(4) = '1') else '1';

   -- {HK, MK, LK, HP, MP, LP, up, down, left, right}: JTFRAME buttons 1-6 in MRA order
   -- (LP,MP,SP,LK,MK,HK). Joystick fire = light punch (A), second fire = light kick (Z).
   joystick1 <= keyboard_n(m65_c) &
                keyboard_n(m65_x) &
                (keyboard_n(m65_z) and fire2_1_n) &
                keyboard_n(m65_d) &
                keyboard_n(m65_s) &
                (joy_1_fire_n_i  and keyboard_n(m65_a)) &
                (joy_1_up_n_i    and keyboard_n(m65_up_crsr)) &
                (joy_1_down_n_i  and keyboard_n(m65_vert_crsr)) &
                (joy_1_left_n_i  and keyboard_n(m65_left_crsr)) &
                (joy_1_right_n_i and keyboard_n(m65_horz_crsr));

   joystick2 <= "11" & fire2_2_n & "11" &
                joy_2_fire_n_i &
                joy_2_up_n_i &
                joy_2_down_n_i &
                joy_2_left_n_i &
                joy_2_right_n_i;

   cab_1p    <= keyboard_n(m65_2) & keyboard_n(m65_1);
   coin      <= keyboard_n(m65_6) & keyboard_n(m65_5);

   ---------------------------------------------------------------------------------------------
   -- DIP switches (as the 68000 reads them, see MAME capcom/cps1.cpp, sf2; MRA default ff,fc,9f)
   ---------------------------------------------------------------------------------------------

   -- DSWA: coinage 1 coin 1 credit for both slots, "2 coins to start" off
   dsw_a <= x"FF";

   -- DSWB: 2..0 difficulty, 7 = 1 (easiest) .. 4 = 4 (normal) .. 0 = 8 (hardest)
   dsw_b(7 downto 3) <= "11111";
   dsw_b(2 downto 0) <= "111" when osm_control_i(C_MENU_DIFF_1) = '1' else
                        "110" when osm_control_i(C_MENU_DIFF_2) = '1' else
                        "101" when osm_control_i(C_MENU_DIFF_3) = '1' else
                        "011" when osm_control_i(C_MENU_DIFF_5) = '1' else
                        "010" when osm_control_i(C_MENU_DIFF_6) = '1' else
                        "001" when osm_control_i(C_MENU_DIFF_7) = '1' else
                        "000" when osm_control_i(C_MENU_DIFF_8) = '1' else
                        "100";

   -- DSWC: 2 free play, 3 freeze, 4 flip, 5 demo sounds, 6 allow continue, 7 game mode (0 = test).
   -- All are active low.
   dsw_c(1 downto 0) <= "11";
   dsw_c(2) <= not osm_control_i(C_MENU_FREEPLAY);
   dsw_c(3) <= '1';
   dsw_c(4) <= not osm_control_i(C_MENU_FLIP);
   dsw_c(5) <= not osm_control_i(C_MENU_DEMOSND);
   dsw_c(6) <= not osm_control_i(C_MENU_CONTINUE);
   dsw_c(7) <= not osm_control_i(C_MENU_TESTMODE);

   ---------------------------------------------------------------------------------------------
   -- The game
   ---------------------------------------------------------------------------------------------

   i_game : entity work.jtcps1_m65
      port map (
         rst            => rst96,
         clk            => clk_main_i,
         rst48          => rst48,
         clk48          => clk48_i,

         pxl_cen        => pxl_cen,
         pxl2_cen       => pxl2_cen,
         red            => video_red_o,
         green          => video_green_o,
         blue           => video_blue_o,
         LHBL           => lhbl,
         LVBL           => lvbl,
         HS             => video_hs_o,
         VS             => video_vs_o,

         snd_left       => snd_left,
         snd_right      => snd_right,

         cab_1p         => cab_1p,
         coin           => coin,
         joystick1      => joystick1,
         joystick2      => joystick2,
         service        => keyboard_n(m65_9),
         dip_test       => '1',
         dip_pause      => keyboard_n(m65_capslock) and not pause_i,
         dipsw          => dsw_c & dsw_b & dsw_a,
         turbo          => osm_control_i(C_MENU_TURBO),
         dip_flip       => open,

         dn_clk         => dn_clk_i,
         dn_addr        => dn_addr_i(17 downto 0),
         dn_data        => dn_data_i,
         dn_snd_we      => dn_snd_wr_i,
         dn_pcm_we      => dn_pcm_wr_i,
         dn_hdr_we      => dn_cfg_wr_i,

         main_addr      => main_addr,
         main_cs        => main_cs,
         main_data      => main_data,
         main_ok        => main_ok,
         obj_addr       => obj_addr,
         obj_data       => obj_data,
         obj_ok         => obj_ok,
         scr_addr       => scr_addr,
         scr_cs         => scr_cs,
         scr_data       => scr_data,
         scr_ok         => scr_ok,
         scr2_addr      => scr2_addr,
         scr2_cs        => scr2_cs,
         scr2_data      => scr2_data,
         scr2_ok        => scr2_ok,
         scr3_addr      => scr3_addr,
         scr3_cs        => scr3_cs,
         scr3_data      => scr3_data,
         scr3_ok        => scr3_ok
      ); -- i_game

   video_ce_o     <= pxl_cen;
   video_ce_ovl_o <= pxl2_cen;       -- OSM overlay runs at the doubled pixel rate
   video_hblank_o <= not lhbl;
   video_vblank_o <= not lvbl;

   -- clk48 -> clk96: both come from the same MMCM
   p_audio : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         audio_left_o  <= snd_left;
         audio_right_o <= snd_right;
      end if;
   end process p_audio;

   ---------------------------------------------------------------------------------------------
   -- 68000 program and graphics in HyperRAM
   ---------------------------------------------------------------------------------------------

   i_loader : entity work.sf2_loader
      generic map (
         G_MAIN_BASE => C_HR_SF2_MAIN,
         G_GFX_BASE  => C_HR_SF2_GFX
      )
      port map (
         qnice_clk_i  => dn_clk_i,
         qnice_rst_i  => dn_rst_i,
         qnice_addr_i => dn_addr_i,
         qnice_data_i => dn_data_i,
         qnice_main_i => dn_main_wr_i,
         qnice_gfx_i  => dn_gfx_wr_i,
         qnice_wait_o => dn_wait_o,
         clk_i        => clk_main_i,
         wr_valid_o   => ld_valid,
         wr_addr_o    => ld_addr,
         wr_data_o    => ld_data,
         wr_ready_i   => ld_ready
      ); -- i_loader

   i_hr_bridge : entity work.sf2_hr_bridge
      generic map (
         G_MAIN_BASE => C_HR_SF2_MAIN,
         G_GFX_BASE  => C_HR_SF2_GFX
      )
      port map (
         clk_i                 => clk_main_i,
         rst_i                 => hr_reset_i,
         main_cs_i             => main_cs,
         main_addr_i           => main_addr,
         main_data_o           => main_data,
         main_ok_o             => main_ok,
         obj_addr_i            => obj_addr,
         obj_data_o            => obj_data,
         obj_ok_o              => obj_ok,
         scr_cs_i              => scr_cs,
         scr_addr_i            => scr_addr,
         scr_data_o            => scr_data,
         scr_ok_o              => scr_ok,
         scr2_cs_i             => scr2_cs,
         scr2_addr_i           => scr2_addr,
         scr2_data_o           => scr2_data,
         scr2_ok_o             => scr2_ok,
         scr3_cs_i             => scr3_cs,
         scr3_addr_i           => scr3_addr,
         scr3_data_o           => scr3_data,
         scr3_ok_o             => scr3_ok,
         ld_valid_i            => ld_valid,
         ld_addr_i             => ld_addr,
         ld_data_i             => ld_data,
         ld_ready_o            => ld_ready,
         m_avm_write_o         => hr_write_o,
         m_avm_read_o          => hr_read_o,
         m_avm_address_o       => hr_address_o,
         m_avm_writedata_o     => hr_writedata_o,
         m_avm_byteenable_o    => hr_byteenable_o,
         m_avm_burstcount_o    => hr_burstcount_o,
         m_avm_readdata_i      => hr_readdata_i,
         m_avm_readdatavalid_i => hr_readdatavalid_i,
         m_avm_waitrequest_i   => hr_waitrequest_i
      ); -- i_hr_bridge

   ---------------------------------------------------------------------------------------------
   -- Keyboard
   ---------------------------------------------------------------------------------------------

   i_keyboard : entity work.keyboard
      port map (
         clk_main_i      => clk_main_i,
         key_num_i       => kb_key_num_i,
         key_pressed_n_i => kb_key_pressed_n_i,
         example_n_o     => keyboard_n
      ); -- i_keyboard

end architecture synthesis;
