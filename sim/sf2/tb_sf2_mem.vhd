-- Checks sf2_loader + sf2_hr_bridge: byte packing, word addresses, read assembly
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sf2_mem is
end entity;

architecture sim of tb_sf2_mem is
   constant C_MAIN : natural := 16#080000#;
   constant C_GFX  : natural := 16#100000#;

   signal qclk, clk : std_logic := '0';
   signal q_addr    : std_logic_vector(27 downto 0) := (others => '0');
   signal q_data    : std_logic_vector(7 downto 0) := (others => '0');
   signal q_main, q_gfx, q_wait : std_logic := '0';

   signal ld_valid, ld_ready : std_logic;
   signal ld_addr  : std_logic_vector(21 downto 0);
   signal ld_data  : std_logic_vector(15 downto 0);

   signal main_cs  : std_logic := '0';
   signal main_addr: std_logic_vector(21 downto 1) := (others => '0');
   signal main_data: std_logic_vector(15 downto 0);
   signal main_ok  : std_logic;
   signal obj_addr : std_logic_vector(22 downto 2) := (others => '1');
   signal obj_data : std_logic_vector(31 downto 0);
   signal obj_ok   : std_logic;
   signal scr_cs   : std_logic := '0';
   signal scr_addr : std_logic_vector(22 downto 2) := (others => '0');
   signal scr_data : std_logic_vector(31 downto 0);
   signal scr_ok   : std_logic;

   signal wr, rd, wreq, rdv : std_logic;
   signal addr     : std_logic_vector(31 downto 0);
   signal wdata, rdata : std_logic_vector(15 downto 0);
   signal bcnt     : std_logic_vector(7 downto 0);
   signal err      : std_logic;
   signal rst      : std_logic := '1';
   signal done     : boolean := false;
   signal nwrites  : natural := 0;
   signal chk_start, chk_busy : std_logic := '0';
   signal chk_res  : std_logic_vector(2 downto 0);
   signal corrupt  : boolean := false;
   signal nreads   : natural := 0;
   signal maxq     : natural := 0;

   type mem_t is array (0 to 2**22 - 1) of std_logic_vector(15 downto 0);
begin
   qclk <= not qclk after 10 ns when not done;    -- 50 MHz
   clk  <= not clk after 5.208 ns when not done;  -- 96 MHz

   i_loader : entity work.sf2_loader
      generic map (G_MAIN_BASE => C_MAIN, G_GFX_BASE => C_GFX)
      port map (qnice_clk_i => qclk, qnice_rst_i => '0', qnice_addr_i => q_addr, qnice_data_i => q_data,
                qnice_main_i => q_main, qnice_gfx_i => q_gfx, qnice_wait_o => q_wait,
                clk_i => clk, wr_valid_o => ld_valid, wr_addr_o => ld_addr, wr_data_o => ld_data,
                wr_ready_i => ld_ready);

   i_bridge : entity work.sf2_hr_bridge
      generic map (G_MAIN_BASE => C_MAIN, G_GFX_BASE => C_GFX)
      port map (clk_i => clk, rst_i => rst,
                main_cs_i => main_cs, main_addr_i => main_addr, main_data_o => main_data, main_ok_o => main_ok,
                obj_addr_i => obj_addr, obj_data_o => obj_data, obj_ok_o => obj_ok,
                scr_cs_i => scr_cs, scr_addr_i => scr_addr, scr_data_o => scr_data, scr_ok_o => scr_ok,
                ld_valid_i => ld_valid, ld_addr_i => ld_addr, ld_data_i => ld_data, ld_ready_o => ld_ready,
                m_avm_write_o => wr, m_avm_read_o => rd, m_avm_address_o => addr, m_avm_writedata_o => wdata,
                m_avm_byteenable_o => open, m_avm_burstcount_o => bcnt, m_avm_readdata_i => rdata,
                m_avm_readdatavalid_i => rdv, m_avm_waitrequest_i => wreq, error_o => err,
                chk_start_i => chk_start, chk_busy_o => chk_busy, chk_result_o => chk_res);

   -- Avalon memory: waitrequest every other cycle, read latency 12 cycles, pipelined
   -- reads (bursts are queued and returned in order, like the HyperRAM controller)
   p_mem : process (clk)
      type nat_arr is array (0 to 15) of natural;
      variable mem   : mem_t;
      variable t     : natural := 0;
      variable qa, qn, qt : nat_arr;
      variable qw, qr, qc : natural := 0;
      variable inflight   : natural := 0;
   begin
      if rising_edge(clk) then
         t := t + 1;
         rdv <= '0';
         if wr = '1' and wreq = '0' then
            mem(to_integer(unsigned(addr(21 downto 0)))) := wdata;
            nwrites <= nwrites + 1;
         end if;
         if corrupt then
            mem(C_GFX + 5) := x"DEAD";
         end if;
         if rd = '1' and wreq = '0' then
            qa(qw) := to_integer(unsigned(addr(21 downto 0)));
            qn(qw) := to_integer(unsigned(bcnt));
            qt(qw) := t + 12;
            qw := (qw + 1) mod 16; qc := qc + 1;
            nreads <= nreads + 1;
         end if;
         if qc > 0 and t >= qt(qr) then
            rdata <= mem(qa(qr)); rdv <= '1';
            qa(qr) := qa(qr) + 1; qn(qr) := qn(qr) - 1;
            if qn(qr) = 0 then
               qr := (qr + 1) mod 16; qc := qc - 1;
            end if;
         end if;
         if qc > maxq then maxq <= qc; end if;
         if t mod 2 = 0 then wreq <= '1'; else wreq <= '0'; end if;
      end if;
   end process;

   p_stim : process
      procedure qwrite(dev : natural; a : natural; d : natural) is
      begin
         wait until rising_edge(qclk);
         q_addr <= std_logic_vector(to_unsigned(a, 28));
         q_data <= std_logic_vector(to_unsigned(d, 8));
         if dev = 0 then q_main <= '1'; else q_gfx <= '1'; end if;
         wait until rising_edge(qclk);
         while q_wait = '1' loop wait until rising_edge(qclk); end loop;
         q_main <= '0'; q_gfx <= '0';
      end procedure;
   begin
      wait for 100 ns;
      rst <= '0';
      for i in 0 to 63 loop qwrite(0, i, i); end loop;
      for i in 0 to 63 loop qwrite(1, i, 16#80# + i); end loop;
      wait for 2 us;

      -- ROM self-check: both regions read back and match
      assert chk_res = "000" report "check ran before it was started" severity error;
      wait until rising_edge(clk); chk_start <= '1';
      wait until rising_edge(clk); chk_start <= '0';
      wait until rising_edge(clk);
      wait until rising_edge(clk);
      assert chk_busy = '1' report "check did not start" severity error;
      wait until rising_edge(clk) and chk_busy = '0';
      assert chk_res = "010" report "check result " & to_string(chk_res) & ", expected 010" severity error;

      wait until rising_edge(clk);
      main_addr <= std_logic_vector(to_unsigned(3, 21)); main_cs <= '1';
      wait until rising_edge(clk) and main_ok = '1';
      assert main_data = x"0607" report "main word 3 = " & to_hstring(main_data) severity error;
      main_addr <= std_logic_vector(to_unsigned(20, 21));
      wait until rising_edge(clk);
      assert main_ok = '0' report "main_ok stayed high after the address changed" severity error;
      wait until rising_edge(clk) and main_ok = '1';
      assert main_data = x"2829" report "main word 20 = " & to_hstring(main_data) severity error;
      -- back to the first line: a cache hit, ok after one clock
      main_addr <= std_logic_vector(to_unsigned(5, 21));
      wait until rising_edge(clk);
      wait until rising_edge(clk);
      assert main_ok = '1' report "word 5 was not a one-clock cache hit" severity error;
      assert main_data = x"0A0B" report "main word 5 = " & to_hstring(main_data) severity error;
      -- same set, two more tags: evicts the least recently used way (the line of word 3)
      main_addr <= std_logic_vector(to_unsigned(16#400# + 1, 21));
      wait until rising_edge(clk) and main_ok = '1';
      main_addr <= std_logic_vector(to_unsigned(16#800# + 1, 21));
      wait until rising_edge(clk) and main_ok = '1';
      main_addr <= std_logic_vector(to_unsigned(16#400# + 2, 21));
      wait until rising_edge(clk);
      wait until rising_edge(clk);
      assert main_ok = '1' report "line 0x400 should still be cached" severity error;
      main_addr <= std_logic_vector(to_unsigned(7, 21));
      wait until rising_edge(clk);
      wait until rising_edge(clk);
      assert main_ok = '0' report "line 0 should have been evicted" severity error;
      wait until rising_edge(clk) and main_ok = '1';
      assert main_data = x"0E0F" report "main word 7 = " & to_hstring(main_data) severity error;
      main_cs <= '0';

      obj_addr <= std_logic_vector(to_unsigned(1, 21));
      wait until rising_edge(clk) and obj_ok = '1';
      assert obj_data = x"87868584" report "obj @4 = " & to_hstring(obj_data) severity error;

      scr_addr <= std_logic_vector(to_unsigned(15, 21)); scr_cs <= '1';
      wait until rising_edge(clk) and scr_ok = '1';
      assert scr_data = x"BFBEBDBC" report "scr @60 = " & to_hstring(scr_data) severity error;

      -- all three clients at once: main refill, obj row and scr row in flight together
      scr_cs <= '0';
      wait until rising_edge(clk);
      main_addr <= std_logic_vector(to_unsigned(16#13#, 21)); main_cs <= '1';
      obj_addr  <= std_logic_vector(to_unsigned(2, 21));
      scr_addr  <= std_logic_vector(to_unsigned(7, 21)); scr_cs <= '1';
      for k in 0 to 200 loop
         wait until rising_edge(clk);
         exit when main_ok = '1' and obj_ok = '1' and scr_ok = '1';
      end loop;
      assert main_ok = '1' and obj_ok = '1' and scr_ok = '1' report "concurrent reads did not all finish" severity error;
      assert main_data = x"2627" report "main word 0x13 = " & to_hstring(main_data) severity error;
      assert obj_data = x"8B8A8988" report "obj @8 = " & to_hstring(obj_data) severity error;
      assert scr_data = x"9F9E9D9C" report "scr @28 = " & to_hstring(scr_data) severity error;
      assert maxq >= 2 report "never more than one read in flight" severity error;
      -- the other half of each row is already buffered
      obj_addr <= std_logic_vector(to_unsigned(3, 21));
      scr_addr <= std_logic_vector(to_unsigned(6, 21));
      wait for 1 ps;
      assert obj_ok = '1' and obj_data = x"8F8E8D8C" report "obj second half not a hit: " & to_hstring(obj_data) severity error;
      assert scr_ok = '1' and scr_data = x"9B9A9998" report "scr second half not a hit: " & to_hstring(scr_data) severity error;
      report "max reads in flight: " & integer'image(maxq);

      -- corrupt one graphics word: the check must report 101
      main_cs <= '0'; scr_cs <= '0';
      corrupt <= true;
      wait until rising_edge(clk); corrupt <= false; chk_start <= '1';
      wait until rising_edge(clk); chk_start <= '0';
      wait until rising_edge(clk) and chk_busy = '1';
      wait until rising_edge(clk) and chk_busy = '0';
      assert chk_res = "101" report "corrupt check result " & to_string(chk_res) & ", expected 101" severity error;

      assert err = '0' report "bridge timeout" severity error;
      assert nwrites = 64 report "HyperRAM writes: " & integer'image(nwrites) & ", expected 64" severity error;
      report "tb_sf2_mem done";
      done <= true;
      wait;
   end process;
end architecture;
