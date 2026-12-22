----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Framework
--
-- Global constants
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
----------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

library work;
use work.qnice_tools.all;
use work.video_modes_pkg.all;

package globals is

----------------------------------------------------------------------------------------------------------
-- QNICE Firmware
----------------------------------------------------------------------------------------------------------

-- QNICE Firmware: Use the regular QNICE "operating system" called "Monitor" while developing and
-- debugging the firmware/ROM itself. If you are using the M2M ROM (the "Shell") as provided by the
-- framework, then always use the release version of the M2M firmware: QNICE_FIRMWARE_M2M
--
-- Hint: You need to run QNICE/tools/make-toolchain.sh to obtain "monitor.rom" and
-- you need to run CORE/m2m-rom/make_rom.sh to obtain the .rom file
constant QNICE_FIRMWARE_MONITOR   : string  := "../../../M2M/QNICE/monitor/monitor.rom";    -- debug/development
constant QNICE_FIRMWARE_M2M       : string  := "../../../CORE/m2m-rom/m2m-rom.rom";         -- release

-- Select firmware here
constant QNICE_FIRMWARE           : string  := QNICE_FIRMWARE_M2M;

----------------------------------------------------------------------------------------------------------
-- Clock Speed(s)
--
-- Important: Make sure that you use very exact numbers - down to the actual Hertz - because some cores
-- rely on these exact numbers. By default M2M supports one core clock speed. In case you need more,
-- then add all the clocks speeds here by adding more constants.
----------------------------------------------------------------------------------------------------------

-- Street Fighter II: jtcps1 runs its video and graphics at 96 MHz (clk) and its CPUs at 48 MHz (clk48).
-- The MMCM in clk.vhd makes 100 MHz * 48 / 5 / 10 = 96 MHz and / 20 = 48 MHz. Pixel clock = 96 / 12 = 8 MHz.
constant CORE_CLK_SPEED       : natural := 96_000_000;     -- jtcps1 clk (JTFRAME_SDRAM96); clk48 = half of it

-- System clock speed (crystal that is driving the FPGA) and QNICE clock speed
-- !!! Do not touch !!!
constant BOARD_CLK_SPEED      : natural := 100_000_000;
constant QNICE_CLK_SPEED      : natural := 50_000_000;   -- a change here has dependencies in qnice_globals.vhd

----------------------------------------------------------------------------------------------------------
-- Video Mode
----------------------------------------------------------------------------------------------------------

-- Rendering constants (in pixels)
--    VGA_*   size of the core's target output post scandoubler
--    If in doubt, use twice the values found in this link:
--    https://mister-devel.github.io/MkDocs_MiSTer/advanced/nativeres/#arcade-core-default-native-resolutions
-- CPS1: 384 x 224 native, scandoubled to 768 x 448
-- Note: ascal's frame buffer in HyperRAM is sized from these values (digital_pipeline.vhd):
-- 2**ceil(log2(768 * 448 * 3)) = 1 MB at HyperRAM address 0.
constant VGA_DX               : natural := 768;
constant VGA_DY               : natural := 448;

-- Optional analog VGA Standard-mode sync reshaping.
-- Keep this OFF unless the core's scandoubled timing needs different sync
-- pulse widths or polarities for reliable PC-VGA monitor classification.
-- Example using the canonical 640x480@60 pulse profile when video_clk equals
-- CORE_CLK_SPEED:
-- constant VGA_STD_SYNC : vga_sync_reshaper_cfg_t :=
--    make_vga_sync_reshaper_cfg(C_VGA_SYNC_DMT_640X480_60, CORE_CLK_SPEED);
constant VGA_STD_SYNC         : vga_sync_reshaper_cfg_t := C_VGA_SYNC_RESHAPER_OFF;

-- Optional digital HDMI output fitting. UNCROPPED is selected while the
-- core's qnice_zoom_crop_o signal is low; CROPPED is selected while it is
-- high. The aspect presets describe the intended physical picture shape, so
-- M2M also handles HDMI modes with non-square encoded pixels correctly.
-- qnice_hdmi_view_size_o optionally selects one of four rational size
-- fractions for the cropped fit; its binary value indexes slots 0 through 3.
-- Every slot defaults to full size. Example:
-- constant HDMI_VIEW : hdmi_view_cfg_t :=
--    make_hdmi_view_cfg(
--       C_HDMI_FIT_LEGACY,
--       C_HDMI_FIT_10_9,
--       (0 => C_HDMI_SCALE_FULL,
--        1 => make_hdmi_scale(4, 5),
--        2 => make_hdmi_scale(9, 14),
--        3 => C_HDMI_SCALE_FULL));
constant HDMI_VIEW            : hdmi_view_cfg_t := C_HDMI_VIEW_LEGACY;

--    FONT_*  size of one OSM character
constant FONT_FILE            : string  := "../font/Anikki-16x16-m2m.rom";
constant FONT_DX              : natural := 16;
constant FONT_DY              : natural := 16;

-- Constants for the OSM screen memory
constant CHARS_DX             : natural := VGA_DX / FONT_DX;
constant CHARS_DY             : natural := VGA_DY / FONT_DY;
constant CHAR_MEM_SIZE        : natural := CHARS_DX * CHARS_DY;
constant VRAM_ADDR_WIDTH      : natural := f_log2(CHAR_MEM_SIZE);

----------------------------------------------------------------------------------------------------------
-- HyperRAM memory map (in units of 4kW)
----------------------------------------------------------------------------------------------------------

constant C_HMAP_M2M           : std_logic_vector(15 downto 0) := x"0000";     -- Reserved for the M2M framework
constant C_HMAP_DEMO          : std_logic_vector(15 downto 0) := x"0200";     -- Start address reserved for core

-- Street Fighter II in HyperRAM (word addresses; the HyperRAM holds 4M words = 8 MB).
-- The core writes these itself (sf2_loader.vhd, two bytes per word): the M2M HyperRAM ROM type
-- stores one byte per word and would not fit.
--    0x000000 - 0x03FFFF  ascal frame buffer (M2M). ascal's window is 1 MB (768x448), but the image it
--                         stores is the 384x224 one: 9 bursts of 128 bytes x 224 lines = 252 kB.
--                         512 kB are kept for it. Triple buffering must stay off (qnice_ascal_triplebuf_o
--                         = '0'): it would put buffers 2 and 3 at 1 MB and 2 MB, over the ROMs.
--    0x040000 - 0x0FFFFF  main ROM, up to 1.5 MB, 68000 program
--    0x100000 - 0x3FFFFF  sf2_gfx.rom,  6 MB, graphics
constant C_HR_SF2_MAIN        : natural := 16#040000#;
constant C_HR_SF2_GFX         : natural := 16#100000#;


----------------------------------------------------------------------------------------------------------
-- Virtual Drive Management System
----------------------------------------------------------------------------------------------------------

-- Virtual drive management system (handled by vdrives.vhd and the firmware)
-- If you are not using virtual drives, make sure that:
--    C_VDNUM        is 0
--    C_VD_DEVICE    is x"EEEE"
--    C_VD_BUFFER    is (x"EEEE", x"EEEE")
-- Otherwise make sure that you wire C_VD_DEVICE in the qnice_ramrom_devices process and that you
-- have as many appropriately sized RAM buffers for disk images as you have drives
-- Street Fighter II core devices (QNICE device IDs must be >= 0x0100). The Shell writes one file byte per
-- QNICE write, with the byte offset within the file as the address.
constant C_DEV_SF2_MAIN       : std_logic_vector(15 downto 0) := x"0100";     -- 68000 program -> HyperRAM
constant C_DEV_SF2_GFX        : std_logic_vector(15 downto 0) := x"0101";     -- graphics      -> HyperRAM
constant C_DEV_SF2_SND        : std_logic_vector(15 downto 0) := x"0102";     -- Z80 program   -> BRAM
constant C_DEV_SF2_PCM        : std_logic_vector(15 downto 0) := x"0103";     -- OKI samples   -> BRAM
constant C_DEV_SF2_CFG        : std_logic_vector(15 downto 0) := x"0104";     -- 64-byte header -> jtcps1

type vd_buf_array is array(natural range <>) of std_logic_vector;
constant C_VDNUM              : natural := 0;                                          -- no virtual drives
constant C_VD_DEVICE          : std_logic_vector(15 downto 0) := x"EEEE";
constant C_VD_BUFFER          : vd_buf_array := (x"EEEE", x"EEEE");

----------------------------------------------------------------------------------------------------------
-- System for handling simulated cartridges and ROM loaders
----------------------------------------------------------------------------------------------------------

type crtrom_buf_array is array(natural range<>) of std_logic_vector;
constant ENDSTR : character := character'val(0);

-- Cartridges and ROMs can be stored into QNICE devices, HyperRAM and SDRAM
constant C_CRTROMTYPE_DEVICE     : std_logic_vector(15 downto 0) := x"0000";
constant C_CRTROMTYPE_HYPERRAM   : std_logic_vector(15 downto 0) := x"0001";
constant C_CRTROMTYPE_SDRAM      : std_logic_vector(15 downto 0) := x"0002";           -- @TODO/RESERVED for future R4 boards

-- Types of automatically loaded ROMs:
-- If a mandatory file is missing, then the core outputs the missing file and goes fatal
constant C_CRTROMTYPE_MANDATORY  : std_logic_vector(15 downto 0) := x"0003";
constant C_CRTROMTYPE_OPTIONAL   : std_logic_vector(15 downto 0) := x"0004";


-- Manually loadable ROMs and cartridges as defined in config.vhd
-- If you are not using this, then make sure that:
--    C_CRTROM_MAN_NUM    is 0
--    C_CRTROMS_MAN       is (x"EEEE", x"EEEE", x"EEEE")
-- Each entry of the array consists of two constants:
--    1) Type of CRT or ROM: Load to a QNICE device, load into HyperRAM, load into SDRAM
--    2) If (1) = QNICE device, then this is the device ID
--       else it is a 4k window in HyperRAM or in SDRAM
-- In case we are loading to a QNICE device, then the control and status register is located at the 4k window 0xFFFF.
-- @TODO: See @TODO for more details about the control and status register
constant C_CRTROMS_MAN_NUM       : natural := 0;                                       -- amount of manually loadable ROMs and carts; maximum is 16
constant C_CRTROMS_MAN           : crtrom_buf_array := ( x"EEEE", x"EEEE",
                                                         x"EEEE");                     -- Always finish the array using x"EEEE"

-- Automatically loaded ROMs: These ROMs are loaded before the core starts
--
-- Works similar to manually loadable ROMs and cartridges and each line item has two additional parameters:
--    1) and 2) see above
--    3) Mandatory or optional ROM
--    4) Start address of ROM file name within C_CRTROM_AUTO_NAMES
-- If you are not using this, then make sure that:
--    C_CRTROMS_AUTO_NUM  is 0
--    C_CRTROMS_AUTO      is (x"EEEE", x"EEEE", x"EEEE", x"EEEE", x"EEEE")
-- How to pass the filenames of the ROMs to the framework:
--    C_CRTROMS_AUTO_NAMES is a concatenation of all filenames (see config.vhd's WHS_DATA for an example of how to concatenate)
--    The start addresses of the filename can be determined similarly to how it is done in config.vhd's HELP_x_START
--    using a concatenated addition and VHDL's string length operator.
--    IMPORTANT: a) The framework is not doing any consistency or error check when it comes to C_CRTROMS_AUTO_NAMES, so you
--                  need to be extra careful that the string itself plus the start position of the namex are correct.
--               b) Don't forget to zero-terminate each of your substrings of C_CRTROMS_AUTO_NAMES by adding "& ENDSTR;"
--               c) Don't forget to finish the C_CRTROMS_AUTO array with x"EEEE"

-- ROM files: build them from the MAME sf2 zip with tools/build_sf2_roms.py and copy the folder
-- arcade/sf2 to the root of the SD card. The header is loaded last: its last byte starts the
-- header playback into jtcps1 (see jtcps1_m65.v).
constant ROM_MAIN       : string := "/arcade/sf2ce/sf2ce_main.rom" & ENDSTR;     -- 68000 program  -> HyperRAM
constant ROM_GFX        : string := "/arcade/sf2ce/sf2ce_gfx.rom"  & ENDSTR;     -- graphics       -> HyperRAM
constant ROM_SND        : string := "/arcade/sf2ce/sf2ce_snd.rom"  & ENDSTR;     -- Z80 program    -> BRAM
constant ROM_PCM        : string := "/arcade/sf2ce/sf2ce_pcm.rom"  & ENDSTR;     -- OKI samples    -> BRAM
constant ROM_CFG        : string := "/arcade/sf2ce/sf2ce_cfg.rom"  & ENDSTR;     -- jtcps1 header  -> core

constant ROM_MAIN_START : std_logic_vector(15 downto 0) := x"0000";
constant ROM_GFX_START  : std_logic_vector(15 downto 0) := std_logic_vector(unsigned(ROM_MAIN_START) + ROM_MAIN'length);
constant ROM_SND_START  : std_logic_vector(15 downto 0) := std_logic_vector(unsigned(ROM_GFX_START)  + ROM_GFX'length);
constant ROM_PCM_START  : std_logic_vector(15 downto 0) := std_logic_vector(unsigned(ROM_SND_START)  + ROM_SND'length);
constant ROM_CFG_START  : std_logic_vector(15 downto 0) := std_logic_vector(unsigned(ROM_PCM_START)  + ROM_PCM'length);

constant C_CRTROMS_AUTO_NUM      : natural := 5;                                       -- Amount of automatically loadable ROMs and carts, maximum is 16
constant C_CRTROMS_AUTO_NAMES    : string  := ROM_MAIN & ROM_GFX & ROM_SND & ROM_PCM & ROM_CFG & ENDSTR;
constant C_CRTROMS_AUTO          : crtrom_buf_array := (
      C_CRTROMTYPE_DEVICE, C_DEV_SF2_MAIN, C_CRTROMTYPE_MANDATORY, ROM_MAIN_START,
      C_CRTROMTYPE_DEVICE, C_DEV_SF2_GFX,  C_CRTROMTYPE_MANDATORY, ROM_GFX_START,
      C_CRTROMTYPE_DEVICE, C_DEV_SF2_SND,  C_CRTROMTYPE_MANDATORY, ROM_SND_START,
      C_CRTROMTYPE_DEVICE, C_DEV_SF2_PCM,  C_CRTROMTYPE_MANDATORY, ROM_PCM_START,
      C_CRTROMTYPE_DEVICE, C_DEV_SF2_CFG,  C_CRTROMTYPE_MANDATORY, ROM_CFG_START,
      x"EEEE");                                                                        -- Always finish the array using x"EEEE"                     -- Always finish the array using x"EEEE"

----------------------------------------------------------------------------------------------------------
-- Audio filters
--
-- If you use audio filters, then you need to copy the correct values from the MiSTer core
-- that you are porting: sys/sys_top.v
----------------------------------------------------------------------------------------------------------

-- Sample values from the C64: @TODO: Adjust to your needs
constant audio_flt_rate : std_logic_vector(31 downto 0) := std_logic_vector(to_signed(7056000, 32));
constant audio_cx       : std_logic_vector(39 downto 0) := std_logic_vector(to_signed(4258969, 40));
constant audio_cx0      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(3, 8));
constant audio_cx1      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(2, 8));
constant audio_cx2      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(1, 8));
constant audio_cy0      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed(-6216759, 24));
constant audio_cy1      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed( 6143386, 24));
constant audio_cy2      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed(-2023767, 24));
constant audio_att      : std_logic_vector( 4 downto 0) := "00000";
constant audio_mix      : std_logic_vector( 1 downto 0) := "00"; -- 0 - no mix, 1 - 25%, 2 - 50%, 3 - 100% (mono)

----------------------------------------------------------------------------------------------------------
-- Options menu (see tools/gen_menu.py)
----------------------------------------------------------------------------------------------------------

-- BEGIN GENERATED MENU
-- Options menu bit indices: generated by tools/gen_menu.py, do not edit by hand
constant C_MENU_HDMI_16_9_50        : natural := 5;
constant C_MENU_HDMI_16_9_60        : natural := 6;
constant C_MENU_HDMI_4_3_50         : natural := 7;
constant C_MENU_HDMI_5_4_50         : natural := 8;
constant C_MENU_HDMI_640_60         : natural := 9;
constant C_MENU_HDMI_720_5994       : natural := 10;
constant C_MENU_HDMI_800_60         : natural := 11;
constant C_MENU_CRT_EMULATION       : natural := 14;
constant C_MENU_HDMI_ZOOM           : natural := 15;
constant C_MENU_VGA_STD             : natural := 19;
constant C_MENU_VGA_15KHZHSVS       : natural := 20;
constant C_MENU_VGA_15KHZCS         : natural := 21;
constant C_MENU_FLIP_JOYS           : natural := 25;
constant C_MENU_SNES1               : natural := 26;
constant C_MENU_SNES2               : natural := 27;
constant C_MENU_DIFF_1              : natural := 32;
constant C_MENU_DIFF_2              : natural := 33;
constant C_MENU_DIFF_3              : natural := 34;
constant C_MENU_DIFF_4              : natural := 35;
constant C_MENU_DIFF_5              : natural := 36;
constant C_MENU_DIFF_6              : natural := 37;
constant C_MENU_DIFF_7              : natural := 38;
constant C_MENU_DIFF_8              : natural := 39;
constant C_MENU_FREEPLAY            : natural := 42;
constant C_MENU_DEMOSND             : natural := 43;
constant C_MENU_CONTINUE            : natural := 44;
constant C_MENU_FLIP                : natural := 45;
constant C_MENU_TESTMODE            : natural := 46;
constant C_MENU_TURBO               : natural := 47;
-- END GENERATED MENU

end package globals;
