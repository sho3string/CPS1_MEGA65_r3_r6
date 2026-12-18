-- Simulation-only HyperRAM timing model on the framework's 100 MHz Avalon port.
--
-- Reads return hrt_pattern(address), so no 8 MB array is needed; writes are checked
-- against the same pattern. Timing per transaction (100 MHz clocks):
--    G_OVERHEAD clocks (command, latency, turnaround) then one 16-bit word per clock.
-- Competing ascal traffic is modelled as a 128-byte burst (64 words + overhead) that
-- blocks the port every G_ASCAL_PERIOD clocks (0 = no ascal).
-- G_RD_DELAY: extra pipelined delay (clocks) on the read data path. It does not keep
-- the device busy, so it models round-trip latency that several reads in flight can hide.
-- G_CORRUPT_EVERY: every Nth word read back is inverted (to test the error counter); 0 = never.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.hrt_pkg.all;

entity hr_model is
   generic (
      G_OVERHEAD     : natural := 11;
      G_ASCAL_PERIOD : natural := 413;
      G_CORRUPT_EVERY : natural := 0;
      G_RD_DELAY     : natural := 0
   );
   port (
      clk_i            : in  std_logic;
      rst_i            : in  std_logic;
      write_i          : in  std_logic;
      read_i           : in  std_logic;
      address_i        : in  std_logic_vector(31 downto 0);
      writedata_i      : in  std_logic_vector(15 downto 0);
      burstcount_i     : in  std_logic_vector(7 downto 0);
      readdata_o       : out std_logic_vector(15 downto 0);
      readdatavalid_o  : out std_logic;
      waitrequest_o    : out std_logic;
      busy_cycles_o    : out natural;          -- clocks with a core transfer under way
      write_errors_o   : out natural
   );
end entity hr_model;

architecture simulation of hr_model is
   type state_t is (IDLE_ST, ASCAL_ST, RD_LAT_ST, RD_DATA_ST, WR_ST);
   signal state     : state_t := IDLE_ST;
   signal cnt       : natural := 0;
   signal ascal_cnt : natural := 0;
   signal ascal_req : boolean := false;
   signal addr      : unsigned(31 downto 0);
   signal left      : natural;
   signal n_read    : natural := 0;
   signal rd_data   : std_logic_vector(15 downto 0);
   signal rd_valid  : std_logic := '0';
   type data_dl_t is array (0 to G_RD_DELAY) of std_logic_vector(15 downto 0);
   signal data_dl   : data_dl_t;
   signal valid_dl  : std_logic_vector(0 to G_RD_DELAY) := (others => '0');
begin

   waitrequest_o <= '0' when (state = IDLE_ST and not ascal_req and read_i = '1') or
                             (state = WR_ST and cnt = 0) or
                             (state = IDLE_ST and not ascal_req and write_i = '1') else '1';

   data_dl(0)  <= rd_data;
   valid_dl(0) <= rd_valid;
   g_dl : if G_RD_DELAY > 0 generate
      p_dl : process (clk_i)
      begin
         if rising_edge(clk_i) then
            data_dl(1 to G_RD_DELAY)  <= data_dl(0 to G_RD_DELAY-1);
            valid_dl(1 to G_RD_DELAY) <= valid_dl(0 to G_RD_DELAY-1);
         end if;
      end process p_dl;
   end generate g_dl;
   readdata_o      <= data_dl(G_RD_DELAY);
   readdatavalid_o <= valid_dl(G_RD_DELAY);

   p_model : process (clk_i)
      variable a : unsigned(C_HR_AW-1 downto 0);
   begin
      if rising_edge(clk_i) then
         rd_valid <= '0';

         if G_ASCAL_PERIOD > 0 then
            if ascal_cnt = G_ASCAL_PERIOD-1 then
               ascal_cnt <= 0;
               ascal_req <= true;
            else
               ascal_cnt <= ascal_cnt + 1;
            end if;
         end if;

         if state /= IDLE_ST and state /= ASCAL_ST then
            busy_cycles_o <= busy_cycles_o + 1;
         end if;

         case state is
            when IDLE_ST =>
               if ascal_req then
                  ascal_req <= false;
                  state     <= ASCAL_ST;
                  cnt       <= G_OVERHEAD + 64;
               elsif read_i = '1' then
                  addr  <= unsigned(address_i);
                  left  <= to_integer(unsigned(burstcount_i));
                  cnt   <= G_OVERHEAD;
                  state <= RD_LAT_ST;
               elsif write_i = '1' then
                  -- first beat accepted now
                  a := unsigned(address_i(C_HR_AW-1 downto 0));
                  if writedata_i /= hrt_pattern(a) then
                     write_errors_o <= write_errors_o + 1;
                  end if;
                  addr  <= unsigned(address_i) + 1;
                  left  <= to_integer(unsigned(burstcount_i)) - 1;
                  cnt   <= G_OVERHEAD;
                  state <= WR_ST;
               end if;

            when ASCAL_ST =>
               if cnt = 0 then
                  state <= IDLE_ST;
               else
                  cnt <= cnt - 1;
               end if;

            when RD_LAT_ST =>
               if cnt = 0 then
                  state <= RD_DATA_ST;
               else
                  cnt <= cnt - 1;
               end if;

            when RD_DATA_ST =>
               a := addr(C_HR_AW-1 downto 0);
               rd_data <= hrt_pattern(a);
               n_read <= n_read + 1;
               if G_CORRUPT_EVERY > 0 and n_read mod G_CORRUPT_EVERY = G_CORRUPT_EVERY-1 then
                  rd_data <= not hrt_pattern(a);
               end if;
               rd_valid <= '1';
               addr <= addr + 1;
               if left = 1 then
                  state <= IDLE_ST;
               end if;
               left <= left - 1;

            when WR_ST =>
               -- one beat per clock after the overhead (data beats only accepted when cnt = 0)
               if cnt /= 0 then
                  cnt <= cnt - 1;
               elsif write_i = '1' then
                  a := addr(C_HR_AW-1 downto 0);
                  if writedata_i /= hrt_pattern(a) then
                     write_errors_o <= write_errors_o + 1;
                  end if;
                  addr <= addr + 1;
                  if left = 1 then
                     state <= IDLE_ST;
                  end if;
                  left <= left - 1;
               end if;
         end case;

         if rst_i = '1' then
            state <= IDLE_ST;
         end if;
      end if;
   end process p_model;
end architecture simulation;
