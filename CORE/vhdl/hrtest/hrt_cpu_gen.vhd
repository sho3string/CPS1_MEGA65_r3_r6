----------------------------------------------------------------------------------
-- SF2 HyperRAM test: 68000 ROM cache-miss generator
--
-- Stands in for the 68000 behind a ROM cache. Only the misses reach HyperRAM: each
-- miss is one cache-line refill (8 or 16 words, aligned) at a random address in the
-- 1 MB 68000 region. The CPU is stalled while its refill is outstanding, so there is
-- never more than one CPU read in flight.
--
-- misses_i sets the average misses per 64 us line of CPU run time (0 = off). The gap
-- between the end of one refill and the next miss is random, from 0.5x to 1.5x the
-- mean, so misses land at every point of the line. The CPU runs on every line,
-- including vertical blank, like the real one.
--
-- Every returned word is checked against the fill pattern.
--
-- done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.hrt_pkg.all;

entity hrt_cpu_gen is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      enable_i       : in  std_logic;                     -- '0' while HyperRAM is being filled
      misses_i       : in  unsigned(4 downto 0);          -- average misses per line: 0, 4, 8 or 16
      refill_i       : in  unsigned(4 downto 0);          -- words per refill: 8 or 16

      req_valid_o    : out std_logic;
      req_ready_i    : in  std_logic;
      req_addr_o     : out unsigned(C_HR_AW-1 downto 0);
      req_len_o      : out unsigned(4 downto 0);
      rd_valid_i     : in  std_logic;
      rd_data_i      : in  std_logic_vector(15 downto 0);

      err_o          : out std_logic;
      err_addr_o     : out unsigned(C_HR_AW-1 downto 0);
      err_data_o     : out std_logic_vector(15 downto 0)
   );
end entity hrt_cpu_gen;

architecture synthesis of hrt_cpu_gen is

   type state_t is (GAP_ST, REQ_ST, DATA_ST);
   signal state     : state_t := GAP_ST;
   signal gap       : unsigned(11 downto 0) := (others => '0');
   signal lfsr      : std_logic_vector(31 downto 0) := x"1357_9BDF";
   signal req_addr  : unsigned(C_HR_AW-1 downto 0);
   signal rx_addr   : unsigned(C_HR_AW-1 downto 0);
   signal rx_left   : unsigned(4 downto 0);

   function lfsr_next(v : std_logic_vector(31 downto 0)) return std_logic_vector is
   begin
      return v(30 downto 0) & (v(31) xor v(21) xor v(1) xor v(0));
   end function lfsr_next;

   -- Mean gap in core clocks: one line (3072 clocks) / misses
   function mean_gap(m : unsigned(4 downto 0)) return natural is
   begin
      if m = 0 then
         return 0;
      end if;
      return C_LINE_CYCLES / to_integer(m);
   end function mean_gap;

begin

   req_valid_o <= '1' when state = REQ_ST else '0';
   req_addr_o  <= req_addr;
   req_len_o   <= refill_i;

   p_gen : process (clk_i)
      variable mean : natural range 0 to C_LINE_CYCLES;
      variable r    : unsigned(21 downto 0);
   begin
      if rising_edge(clk_i) then
         err_o <= '0';

         case state is
            when GAP_ST =>
               if gap /= 0 then
                  gap <= gap - 1;
               elsif enable_i = '1' and misses_i /= 0 then
                  -- Random line in the 68000 region, aligned to 16 words
                  lfsr     <= lfsr_next(lfsr);
                  req_addr <= to_unsigned(C_CPU_BASE, C_HR_AW) + unsigned("000" & lfsr(18 downto 4) & "0000");
                  state    <= REQ_ST;
               end if;

            when REQ_ST =>
               if req_ready_i = '1' then
                  rx_addr <= req_addr;
                  rx_left <= refill_i;
                  state   <= DATA_ST;
               end if;

            when DATA_ST =>
               if rd_valid_i = '1' then
                  if rd_data_i /= hrt_pattern(rx_addr) then
                     err_o      <= '1';
                     err_addr_o <= rx_addr;
                     err_data_o <= rd_data_i;
                  end if;
                  rx_addr <= rx_addr + 1;
                  rx_left <= rx_left - 1;
                  if rx_left = 1 then
                     -- Next gap: mean/2 + random(0 .. mean)
                     mean  := mean_gap(misses_i);
                     r     := to_unsigned(mean, 12) * unsigned(lfsr(29 downto 20));
                     gap   <= to_unsigned(mean / 2, 12) + r(21 downto 10);
                     lfsr  <= lfsr_next(lfsr);
                     state <= GAP_ST;
                  end if;
               end if;
         end case;

         if rst_i = '1' then
            state <= GAP_ST;
            gap   <= (others => '0');
         end if;
      end if;
   end process p_gen;

end architecture synthesis;
