-- Simulation-only replacement for M2M/vhdl/memory/axi_fifo.vhd (which uses Xilinx xpm_fifo_axis).
-- Behavioural dual-clock FIFO with the same ports. Not for synthesis.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity axi_fifo is
   generic (
      G_DEPTH     : natural;
      G_FILL_SIZE : natural;
      G_DATA_SIZE : natural;
      G_USER_SIZE : natural
   );
   port (
      s_aclk_i        : in  std_logic;
      s_aresetn_i     : in  std_logic;
      s_axis_tready_o : out std_logic;
      s_axis_tvalid_i : in  std_logic;
      s_axis_tdata_i  : in  std_logic_vector(G_DATA_SIZE-1 downto 0);
      s_axis_tkeep_i  : in  std_logic_vector(G_DATA_SIZE/8-1 downto 0);
      s_axis_tlast_i  : in  std_logic;
      s_axis_tuser_i  : in  std_logic_vector(G_USER_SIZE-1 downto 0);
      s_fill_o        : out std_logic_vector(G_FILL_SIZE-1 downto 0);
      m_aclk_i        : in  std_logic;
      m_axis_tready_i : in  std_logic;
      m_axis_tvalid_o : out std_logic;
      m_axis_tdata_o  : out std_logic_vector(G_DATA_SIZE-1 downto 0);
      m_axis_tkeep_o  : out std_logic_vector(G_DATA_SIZE/8-1 downto 0);
      m_axis_tlast_o  : out std_logic;
      m_axis_tuser_o  : out std_logic_vector(G_USER_SIZE-1 downto 0);
      m_fill_o        : out std_logic_vector(G_FILL_SIZE-1 downto 0)
   );
end entity axi_fifo;

architecture simulation of axi_fifo is
   constant C_W : natural := G_DATA_SIZE + G_DATA_SIZE/8 + 1 + G_USER_SIZE;
   type mem_t is array (0 to G_DEPTH-1) of std_logic_vector(C_W-1 downto 0);
   signal mem    : mem_t;
   signal wr_ptr : natural := 0;       -- written in s_aclk domain
   signal rd_ptr : natural := 0;       -- written in m_aclk domain
   signal count_w, count_r : natural;
begin
   count_w <= wr_ptr - rd_ptr;
   count_r <= wr_ptr - rd_ptr;

   s_axis_tready_o <= '1' when count_w < G_DEPTH and s_aresetn_i = '1' else '0';
   s_fill_o        <= std_logic_vector(to_unsigned(count_w mod 2**G_FILL_SIZE, G_FILL_SIZE));
   m_fill_o        <= std_logic_vector(to_unsigned(count_r mod 2**G_FILL_SIZE, G_FILL_SIZE));

   p_wr : process (s_aclk_i)
   begin
      if rising_edge(s_aclk_i) then
         if s_aresetn_i = '0' then
            wr_ptr <= rd_ptr;
         elsif s_axis_tvalid_i = '1' and count_w < G_DEPTH then
            mem(wr_ptr mod G_DEPTH) <= s_axis_tuser_i & s_axis_tlast_i & s_axis_tkeep_i & s_axis_tdata_i;
            wr_ptr <= wr_ptr + 1;
         end if;
      end if;
   end process p_wr;

   m_axis_tvalid_o <= '1' when count_r > 0 else '0';
   m_axis_tdata_o  <= mem(rd_ptr mod G_DEPTH)(G_DATA_SIZE-1 downto 0);
   m_axis_tkeep_o  <= mem(rd_ptr mod G_DEPTH)(G_DATA_SIZE+G_DATA_SIZE/8-1 downto G_DATA_SIZE);
   m_axis_tlast_o  <= mem(rd_ptr mod G_DEPTH)(G_DATA_SIZE+G_DATA_SIZE/8);
   m_axis_tuser_o  <= mem(rd_ptr mod G_DEPTH)(C_W-1 downto C_W-G_USER_SIZE);

   p_rd : process (m_aclk_i)
   begin
      if rising_edge(m_aclk_i) then
         if m_axis_tready_i = '1' and count_r > 0 then
            rd_ptr <= rd_ptr + 1;
         end if;
      end if;
   end process p_rd;
end architecture simulation;
