----------------------------------------------------------------------------------
-- SF2 HyperRAM test: fill engine plus request mux onto one Avalon master
--
-- After reset the mux first writes the test pattern (hrt_pattern) to every word of
-- the graphics and 68000 regions, in 128-word bursts. Then it serves read requests
-- from up to two clients with fixed priority (client 1 = 68000 first). Up to
-- max_inflight_i reads (1 to 8) may be in flight: 1 behaves like one jtframe SDRAM
-- slot, more lets the HyperRAM latency of one read overlap the next ones.
--
-- The Avalon master runs in the core clock domain. mega65.vhd puts an avm_fifo
-- between it and the framework's hr_core_* port (HyperRAM clock domain), so the
-- measured waits include the clock domain crossing, as they will in the real port.
--
-- For every read the mux reports the wait: core clocks from the accepted request
-- to its first data word. With several reads in flight this includes the time the
-- read spent queued behind the earlier ones.
--
-- done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.hrt_pkg.all;

entity hrt_mux is
   port (
      clk_i                 : in  std_logic;
      rst_i                 : in  std_logic;

      fill_done_o           : out std_logic;
      max_inflight_i        : in  unsigned(3 downto 0);   -- 1 to 8 reads in flight

      -- Read clients
      c0_valid_i            : in  std_logic;
      c0_ready_o            : out std_logic;
      c0_addr_i             : in  unsigned(C_HR_AW-1 downto 0);
      c0_len_i              : in  unsigned(4 downto 0);
      c0_rd_valid_o         : out std_logic;
      c1_valid_i            : in  std_logic;
      c1_ready_o            : out std_logic;
      c1_addr_i             : in  unsigned(C_HR_AW-1 downto 0);
      c1_len_i              : in  unsigned(4 downto 0);
      c1_rd_valid_o         : out std_logic;
      rd_data_o             : out std_logic_vector(15 downto 0);

      -- Wait measurement, one pulse per read
      wait_valid_o          : out std_logic;
      wait_client_o         : out std_logic;              -- 0 = client 0, 1 = client 1
      wait_cycles_o         : out unsigned(15 downto 0);

      -- Avalon master (core clock domain)
      m_avm_write_o         : out std_logic;
      m_avm_read_o          : out std_logic;
      m_avm_address_o       : out std_logic_vector(31 downto 0);
      m_avm_writedata_o     : out std_logic_vector(15 downto 0);
      m_avm_byteenable_o    : out std_logic_vector( 1 downto 0);
      m_avm_burstcount_o    : out std_logic_vector( 7 downto 0);
      m_avm_readdata_i      : in  std_logic_vector(15 downto 0);
      m_avm_readdatavalid_i : in  std_logic;
      m_avm_waitrequest_i   : in  std_logic
   );
end entity hrt_mux;

architecture synthesis of hrt_mux is

   type state_t is (FILL_ST, RUN_ST);
   signal state      : state_t := FILL_ST;

   signal fill_addr  : unsigned(C_HR_AW-1 downto 0);      -- address of the next word to write
   signal fill_beat  : natural range 0 to C_FILL_BURST-1;

   signal avm_write  : std_logic := '0';
   signal avm_read   : std_logic := '0';
   signal avm_addr   : unsigned(C_HR_AW-1 downto 0);
   signal avm_burst  : unsigned(7 downto 0);

   -- Reads in flight, in issue order. An entry is written when the Avalon read is
   -- accepted and freed when its last data word arrives.
   constant C_QD     : natural := 8;
   type owner_q_t is array (0 to C_QD-1) of std_logic;
   type len_q_t   is array (0 to C_QD-1) of unsigned(4 downto 0);
   type ts_q_t    is array (0 to C_QD-1) of unsigned(15 downto 0);
   signal q_owner    : owner_q_t;
   signal q_len      : len_q_t;
   signal q_ts       : ts_q_t;
   signal q_wr       : natural range 0 to C_QD-1 := 0;
   signal q_rd       : natural range 0 to C_QD-1 := 0;
   signal inflight   : natural range 0 to C_QD := 0;      -- taken requests not complete yet (incl. the one on the bus)
   signal beat       : unsigned(4 downto 0) := (others => '0');   -- data words received of the head read
   signal req_owner  : std_logic;
   signal req_len    : unsigned(4 downto 0);
   signal now        : unsigned(15 downto 0) := (others => '0');  -- free running

   signal can_take   : std_logic;
   signal head_owner : std_logic;

begin

   m_avm_write_o      <= avm_write;
   m_avm_read_o       <= avm_read;
   m_avm_address_o    <= std_logic_vector(resize(avm_addr, 32));
   m_avm_writedata_o  <= hrt_pattern(fill_addr);
   m_avm_byteenable_o <= "11";
   m_avm_burstcount_o <= std_logic_vector(avm_burst);

   fill_done_o   <= '0' when state = FILL_ST else '1';
   rd_data_o     <= m_avm_readdata_i;
   head_owner    <= q_owner(q_rd);
   c0_rd_valid_o <= m_avm_readdatavalid_i when head_owner = '0' else '0';
   c1_rd_valid_o <= m_avm_readdatavalid_i when head_owner = '1' else '0';

   -- A new request is taken when the bus is free and the in-flight limit allows it
   can_take   <= '1' when state = RUN_ST and avm_read = '0' and inflight < to_integer(max_inflight_i)
                           and inflight < C_QD else '0';
   -- Client 1 (68000 refill) goes first: a stalled CPU costs game speed, the graphics
   -- fetch has slack within its line
   c1_ready_o <= can_take;
   c0_ready_o <= can_take and not c1_valid_i;

   p_fsm : process (clk_i)
      variable take, done : boolean;
   begin
      if rising_edge(clk_i) then
         wait_valid_o <= '0';
         now          <= now + 1;
         take         := false;
         done         := false;

         case state is
            when FILL_ST =>
               -- Write bursts of C_FILL_BURST words. Address and burst count are held for the
               -- whole burst; the data follows fill_addr, one word per accepted beat.
               if avm_write = '0' then
                  avm_write <= '1';
                  avm_addr  <= fill_addr;
                  avm_burst <= to_unsigned(C_FILL_BURST, 8);
                  fill_beat <= 0;
               elsif m_avm_waitrequest_i = '0' then
                  fill_addr <= fill_addr + 1;
                  if fill_beat = C_FILL_BURST-1 then
                     avm_write <= '0';
                     if fill_addr = C_FILL_LAST then
                        state <= RUN_ST;
                     end if;
                  else
                     fill_beat <= fill_beat + 1;
                  end if;
               end if;

            when RUN_ST =>
               -- Issue
               if avm_read = '1' then
                  if m_avm_waitrequest_i = '0' then
                     avm_read         <= '0';
                     q_owner(q_wr)    <= req_owner;
                     q_len(q_wr)      <= req_len;
                     q_ts(q_wr)       <= now;
                     q_wr             <= (q_wr + 1) mod C_QD;
                  end if;
               elsif can_take = '1' then
                  if c1_valid_i = '1' then
                     take      := true;
                     req_owner <= '1';
                     avm_addr  <= c1_addr_i;
                     avm_burst <= resize(c1_len_i, 8);
                     req_len   <= c1_len_i;
                  elsif c0_valid_i = '1' then
                     take      := true;
                     req_owner <= '0';
                     avm_addr  <= c0_addr_i;
                     avm_burst <= resize(c0_len_i, 8);
                     req_len   <= c0_len_i;
                  end if;
                  if take then
                     avm_read <= '1';
                  end if;
               end if;

               -- Receive: words arrive in issue order and belong to the head entry
               if m_avm_readdatavalid_i = '1' then
                  if beat = 0 then
                     wait_valid_o  <= '1';
                     wait_client_o <= q_owner(q_rd);
                     wait_cycles_o <= now - q_ts(q_rd);
                  end if;
                  if beat + 1 = q_len(q_rd) then
                     beat <= (others => '0');
                     q_rd <= (q_rd + 1) mod C_QD;
                     done := true;
                  else
                     beat <= beat + 1;
                  end if;
               end if;
         end case;

         if take and not done then
            inflight <= inflight + 1;
         elsif done and not take then
            inflight <= inflight - 1;
         end if;

         if rst_i = '1' then
            state     <= FILL_ST;
            fill_addr <= to_unsigned(C_FILL_FIRST, C_HR_AW);
            avm_write <= '0';
            avm_read  <= '0';
            q_wr      <= 0;
            q_rd      <= 0;
            inflight  <= 0;
            beat      <= (others => '0');
         end if;
      end if;
   end process p_fsm;

end architecture synthesis;
