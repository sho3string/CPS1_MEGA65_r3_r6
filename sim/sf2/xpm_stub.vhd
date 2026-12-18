-- Behavioural stand-in for xpm_cdc_handshake (GHDL only)
library ieee;
use ieee.std_logic_1164.all;
package vcomponents is
   component xpm_cdc_handshake is
      generic (DEST_EXT_HSK : integer := 1; DEST_SYNC_FF : integer := 4; INIT_SYNC_FF : integer := 0;
               SIM_ASSERT_CHK : integer := 0; SRC_SYNC_FF : integer := 4; WIDTH : integer := 1);
      port (src_clk : in std_logic; src_in : in std_logic_vector(WIDTH-1 downto 0); src_send : in std_logic;
            src_rcv : out std_logic; dest_clk : in std_logic; dest_req : out std_logic;
            dest_ack : in std_logic; dest_out : out std_logic_vector(WIDTH-1 downto 0));
   end component;
end package;

library ieee;
use ieee.std_logic_1164.all;
entity xpm_cdc_handshake is
   generic (DEST_EXT_HSK : integer := 1; DEST_SYNC_FF : integer := 4; INIT_SYNC_FF : integer := 0;
            SIM_ASSERT_CHK : integer := 0; SRC_SYNC_FF : integer := 4; WIDTH : integer := 1);
   port (src_clk : in std_logic; src_in : in std_logic_vector(WIDTH-1 downto 0); src_send : in std_logic;
         src_rcv : out std_logic := '0'; dest_clk : in std_logic; dest_req : out std_logic := '0';
         dest_ack : in std_logic; dest_out : out std_logic_vector(WIDTH-1 downto 0));
end entity;
architecture sim of xpm_cdc_handshake is
   signal send_s : std_logic_vector(2 downto 0) := "000";
   signal ack_s  : std_logic_vector(2 downto 0) := "000";
   signal data   : std_logic_vector(WIDTH-1 downto 0);
begin
   process (src_clk) begin
      if rising_edge(src_clk) then
         ack_s <= ack_s(1 downto 0) & dest_ack;
         if src_send = '1' and ack_s(2) = '0' then data <= src_in; end if;
      end if;
   end process;
   src_rcv <= ack_s(2);
   process (dest_clk) begin
      if rising_edge(dest_clk) then
         send_s <= send_s(1 downto 0) & src_send;
         dest_req <= send_s(2);
         dest_out <= data;
      end if;
   end process;
end architecture;
