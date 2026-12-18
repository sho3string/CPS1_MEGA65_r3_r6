----------------------------------------------------------------------------------
-- Street Fighter II for MEGA65: ROM loader for the HyperRAM regions
--
-- The Shell auto-loads each ROM file through a QNICE core device, one file byte
-- per QNICE write; qnice_dev_addr_i is the byte offset within the file. The M2M
-- HyperRAM loader can't be used here because it stores one byte per 16-bit
-- HyperRAM word, and SF2 needs all 8 MB with two bytes per word.
--
-- This entity packs two bytes into one 16-bit word and hands each word over to
-- the core clock (xpm_cdc_handshake). While a word is still in flight, a write
-- of the next odd byte holds QNICE with qnice_dev_wait_o.
--
-- Byte order (see tools/build_sf2_roms.py and the jtcps1 MRA):
--    68000 program: word n = byte 2n << 8 | byte 2n+1   (sf2_main.rom is in 68000 order)
--    graphics:      word n = byte 2n | byte 2n+1 << 8
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library xpm;
use xpm.vcomponents.all;

entity sf2_loader is
   generic (
      G_MAIN_BASE : natural;                                   -- HyperRAM word address of sf2_main.rom
      G_GFX_BASE  : natural                                    -- HyperRAM word address of sf2_gfx.rom
   );
   port (
      -- QNICE clock domain
      qnice_clk_i    : in  std_logic;
      qnice_rst_i    : in  std_logic;
      qnice_addr_i   : in  std_logic_vector(27 downto 0);      -- byte offset within the file
      qnice_data_i   : in  std_logic_vector(7 downto 0);
      qnice_main_i   : in  std_logic;                          -- write strobe, 68000 program device
      qnice_gfx_i    : in  std_logic;                          -- write strobe, graphics device
      qnice_wait_o   : out std_logic;

      -- Core clock domain: one 16-bit word to write into HyperRAM
      clk_i          : in  std_logic;
      wr_valid_o     : out std_logic;
      wr_addr_o      : out std_logic_vector(21 downto 0);      -- word address
      wr_data_o      : out std_logic_vector(15 downto 0);
      wr_ready_i     : in  std_logic                           -- the word was taken (one cycle)
   );
end entity sf2_loader;

architecture synthesis of sf2_loader is

   constant C_W        : natural := 22 + 16;

   signal strobe       : std_logic;
   signal accepted     : std_logic := '0';
   signal low_byte     : std_logic_vector(7 downto 0) := (others => '0');

   signal src_send     : std_logic := '0';
   signal src_rcv      : std_logic;
   signal src_in       : std_logic_vector(C_W - 1 downto 0) := (others => '0');
   signal busy         : std_logic;
   signal odd          : std_logic;

   signal dest_req     : std_logic;
   signal dest_out     : std_logic_vector(C_W - 1 downto 0);
   signal dest_ack     : std_logic := '0';

begin

   strobe   <= qnice_main_i or qnice_gfx_i;
   odd      <= qnice_addr_i(0);
   busy     <= src_send or src_rcv;

   -- Hold QNICE only for an odd byte that can't be handed over yet
   qnice_wait_o <= strobe and odd and busy and not accepted;

   p_qnice : process (qnice_clk_i)
      variable v_word : std_logic_vector(15 downto 0);
      variable v_addr : unsigned(21 downto 0);
   begin
      if rising_edge(qnice_clk_i) then
         -- one QNICE write can last several cycles: act once per write
         if strobe = '0' then
            accepted <= '0';
         elsif accepted = '0' then
            if odd = '0' then
               low_byte <= qnice_data_i;
               accepted <= '1';
            elsif busy = '0' then
               if qnice_main_i = '1' then
                  v_word := low_byte & qnice_data_i;
                  v_addr := to_unsigned(G_MAIN_BASE, 22) + unsigned(qnice_addr_i(22 downto 1));
               else
                  v_word := qnice_data_i & low_byte;
                  v_addr := to_unsigned(G_GFX_BASE, 22) + unsigned(qnice_addr_i(22 downto 1));
               end if;
               src_in   <= std_logic_vector(v_addr) & v_word;
               src_send <= '1';
               accepted <= '1';
            end if;
         end if;

         if src_rcv = '1' then
            src_send <= '0';
         end if;

         if qnice_rst_i = '1' then
            accepted <= '0';
            src_send <= '0';
         end if;
      end if;
   end process p_qnice;

   i_handshake : xpm_cdc_handshake
      generic map (
         DEST_EXT_HSK   => 1,
         DEST_SYNC_FF   => 3,
         INIT_SYNC_FF   => 0,
         SIM_ASSERT_CHK => 0,
         SRC_SYNC_FF    => 3,
         WIDTH          => C_W
      )
      port map (
         src_clk  => qnice_clk_i,
         src_in   => src_in,
         src_send => src_send,
         src_rcv  => src_rcv,
         dest_clk => clk_i,
         dest_req => dest_req,
         dest_ack => dest_ack,
         dest_out => dest_out
      ); -- i_handshake

   wr_valid_o <= dest_req and not dest_ack;
   wr_addr_o  <= dest_out(C_W - 1 downto 16);
   wr_data_o  <= dest_out(15 downto 0);

   p_core : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if dest_req = '0' then
            dest_ack <= '0';
         elsif wr_ready_i = '1' then
            dest_ack <= '1';
         end if;
      end if;
   end process p_core;

end architecture synthesis;
