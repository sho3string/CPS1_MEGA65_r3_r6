-- Checks sf2_loader + sf2_hr_bridge: byte packing, word addresses, read assembly
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sf2_mem is
end entity;

architecture sim of tb_sf2_mem is
   constant C_MAIN : natural := 16#040000#;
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
   type a3_t is array (2 to 3) of std_logic_vector(22 downto 2);
   type d3_t is array (2 to 3) of std_logic_vector(31 downto 0);
   signal sx_cs    : std_logic_vector(2 to 3) := (others => '0');
   signal sx_addr  : a3_t := (others => (others => '0'));
   signal sx_data  : d3_t;
   signal sx_ok    : std_logic_vector(2 to 3);

   signal wr, rd, wreq, rdv : std_logic;
   signal addr     : std_logic_vector(31 downto 0);
   signal wdata, rdata : std_logic_vector(15 downto 0);
   signal bcnt     : std_logic_vector(7 downto 0);
   signal rst      : std_logic := '1';
   signal done     : boolean := false;
   signal nwrites  : natural := 0;
   signal nreads   : natural := 0;
   signal maxq     : natural := 0;
   signal lowest   : natural := natural'high;
   signal highest  : natural := 0;
   type far_t is array (0 to 5) of natural;
   constant C_FAR  : far_t := (16#002000#, 16#080000#, 16#0FE000#, 16#100000#, 16#17E000#, 16#07E000#);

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
                scr2_cs_i => sx_cs(2), scr2_addr_i => sx_addr(2), scr2_data_o => sx_data(2), scr2_ok_o => sx_ok(2),
                scr3_cs_i => sx_cs(3), scr3_addr_i => sx_addr(3), scr3_data_o => sx_data(3), scr3_ok_o => sx_ok(3),
                ld_valid_i => ld_valid, ld_addr_i => ld_addr, ld_data_i => ld_data, ld_ready_o => ld_ready,
                m_avm_write_o => wr, m_avm_read_o => rd, m_avm_address_o => addr, m_avm_writedata_o => wdata,
                m_avm_byteenable_o => open, m_avm_burstcount_o => bcnt, m_avm_readdata_i => rdata,
                m_avm_readdatavalid_i => rdv, m_avm_waitrequest_i => wreq);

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
            if to_integer(unsigned(addr(21 downto 0))) < lowest  then lowest  <= to_integer(unsigned(addr(21 downto 0))); end if;
            if to_integer(unsigned(addr(21 downto 0))) > highest then highest <= to_integer(unsigned(addr(21 downto 0))); end if;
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
      for i in 0 to 383 loop qwrite(1, i, (16#80# + i) mod 256); end loop;
      -- 1.5 MB program (Champion Edition, Hyper Fighting): one 16-byte line at each of these file
      -- offsets. They share cache set 0 and differ only in the tag; the last pair would alias
      -- if the tag or the refill address dropped bit 20. Byte value = line number * 16 + byte.
      for k in 0 to 5 loop
         for i in 0 to 15 loop qwrite(0, C_FAR(k) + i, (16 * k + i + 16#90#) mod 256); end loop;
      end loop;
      -- first and last graphics word of the 6 MB file must land after the program
      for i in 0 to 3 loop qwrite(1, 16#5FFFFC# + i, 16#F0# + i); end loop;
      wait for 2 us;
      assert lowest >= C_MAIN and highest <= 16#3FFFFF#
         report "loader writes outside the ROM area: " & integer'image(lowest) & " .. " & integer'image(highest) severity error;

      wait until rising_edge(clk);
      main_cs <= '1';
      for pass in 0 to 1 loop
         for k in 0 to 5 loop
            for w in 0 to 7 loop
               main_addr <= std_logic_vector(to_unsigned(C_FAR(k) / 2 + w, 21));
               wait until rising_edge(clk);
               while main_ok /= '1' loop wait until rising_edge(clk); end loop;
               assert main_data = std_logic_vector(to_unsigned((16 * k + 2*w + 16#90#) mod 256, 8)) &
                                  std_logic_vector(to_unsigned((16 * k + 2*w + 16#91#) mod 256, 8))
                  report "main byte offset " & integer'image(C_FAR(k) + 2*w) & " = " & to_hstring(main_data) severity error;
            end loop;
         end loop;
      end loop;
      scr_addr <= std_logic_vector(to_unsigned(16#5FFFFC# / 4, 21)); scr_cs <= '1';
      wait until rising_edge(clk);
      while scr_ok /= '1' loop wait until rising_edge(clk); end loop;
      assert scr_data = x"F3F2F1F0" report "last gfx word = " & to_hstring(scr_data) severity error;
      scr_cs <= '0'; main_cs <= '0';
      -- empty the caches: the checks below count ways from a cold cache
      rst <= '1'; wait for 1 us; rst <= '0';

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
      -- 4 ways: lines 0x1000, 0x2000, 0x3000 (same set as line 0) fill the other ways
      for k in 1 to 3 loop
         main_addr <= std_logic_vector(to_unsigned(16#1000# * k + 1, 21));
         wait until rising_edge(clk) and main_ok = '1';
      end loop;
      main_addr <= std_logic_vector(to_unsigned(6, 21));
      wait until rising_edge(clk);
      wait until rising_edge(clk);
      assert main_ok = '1' and main_data = x"0C0D" report "line 0 should still be cached (4 ways)" severity error;
      -- a fifth tag evicts round robin: way 0 (line 0) first
      main_addr <= std_logic_vector(to_unsigned(16#4000# + 1, 21));
      wait until rising_edge(clk) and main_ok = '1';
      main_addr <= std_logic_vector(to_unsigned(16#1000# + 2, 21));
      wait until rising_edge(clk);
      wait until rising_edge(clk);
      assert main_ok = '1' report "line 0x1000 should still be cached" severity error;
      main_addr <= std_logic_vector(to_unsigned(7, 21));
      wait until rising_edge(clk);
      wait until rising_edge(clk);
      assert main_ok = '0' report "line 0 should have been evicted" severity error;
      wait until rising_edge(clk) and main_ok = '1';
      assert main_data = x"0E0F" report "main word 7 = " & to_hstring(main_data) severity error;
      -- every loaded 68000 word reads back right through the cache
      for a in 0 to 31 loop
         main_addr <= std_logic_vector(to_unsigned(a, 21));
         wait until rising_edge(clk);
         while main_ok /= '1' loop wait until rising_edge(clk); end loop;
         assert main_data = std_logic_vector(to_unsigned(2*a, 8)) & std_logic_vector(to_unsigned(2*a + 1, 8))
            report "main word " & integer'image(a) & " = " & to_hstring(main_data) severity error;
      end loop;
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
      obj_addr  <= std_logic_vector(to_unsigned(32, 21));     -- tile 1, row 0, half 0
      scr_addr  <= std_logic_vector(to_unsigned(7, 21)); scr_cs <= '1';
      for k in 0 to 200 loop
         wait until rising_edge(clk);
         exit when main_ok = '1' and obj_ok = '1' and scr_ok = '1';
      end loop;
      assert main_ok = '1' and obj_ok = '1' and scr_ok = '1' report "concurrent reads did not all finish" severity error;
      assert main_data = x"2627" report "main word 0x13 = " & to_hstring(main_data) severity error;
      assert obj_data = x"03020100" report "obj @128 = " & to_hstring(obj_data) severity error;
      assert scr_data = x"9F9E9D9C" report "scr @28 = " & to_hstring(scr_data) severity error;
      assert maxq >= 2 report "never more than one read in flight" severity error;
      -- the other half of each row is already buffered
      obj_addr <= std_logic_vector(to_unsigned(33, 21));
      scr_addr <= std_logic_vector(to_unsigned(6, 21));
      wait for 1 ps;
      assert obj_ok = '0' report "obj_ok must drop while the cache reads the new address" severity error;
      assert scr_ok = '0' report "scr_ok must drop while the cache reads the new address" severity error;
      wait until rising_edge(clk); wait for 1 ps;
      assert obj_ok = '1' and obj_data = x"07060504" report "obj second half not a one-clock hit: " & to_hstring(obj_data) severity error;
      assert scr_ok = '1' and scr_data = x"9B9A9998" report "scr second half not a one-clock hit: " & to_hstring(scr_data) severity error;
      -- scr rows are 8 words: the first half of a 32-pixel row is cached too
      scr_addr <= std_logic_vector(to_unsigned(4, 21));
      wait until rising_edge(clk); wait for 1 ps;
      assert scr_ok = '1' and scr_data = x"93929190" report "scr @16 not a hit: " & to_hstring(scr_data) severity error;
      -- the row read before (scr @60) is still in the cache
      scr_addr <= std_logic_vector(to_unsigned(15, 21));
      wait until rising_edge(clk); wait for 1 ps;
      assert scr_ok = '1' and scr_data = x"BFBEBDBC" report "scr @60 not cached: " & to_hstring(scr_data) severity error;
      -- the rest of the tile (the next lines) is cached too: row 15, half 1
      obj_addr <= std_logic_vector(to_unsigned(63, 21));
      wait until rising_edge(clk); wait for 1 ps;
      assert obj_ok = '1' and obj_data = x"7F7E7D7C" report "obj tile row 15 not cached: " & to_hstring(obj_data) severity error;
      -- every 32-bit word of two neighbouring cached tiles (0 and 1)
      for a in 0 to 63 loop
         obj_addr <= std_logic_vector(to_unsigned(a, 21));
         wait until rising_edge(clk);
         while obj_ok /= '1' loop wait until rising_edge(clk); end loop;
         assert obj_data = std_logic_vector(to_unsigned((16#80# + 4*a + 3) mod 256, 8)) &
                           std_logic_vector(to_unsigned((16#80# + 4*a + 2) mod 256, 8)) &
                           std_logic_vector(to_unsigned((16#80# + 4*a + 1) mod 256, 8)) &
                           std_logic_vector(to_unsigned((16#80# + 4*a    ) mod 256, 8))
            report "obj @" & integer'image(4*a) & " = " & to_hstring(obj_data) severity error;
      end loop;

      -- V0.15: three scroll buses with their own caches, all clients at once
      main_addr <= std_logic_vector(to_unsigned(16#4003#, 21)); main_cs <= '1';   -- miss (evicted line)
      obj_addr  <= std_logic_vector(to_unsigned(64, 21));                          -- tile 2: miss
      scr_addr  <= std_logic_vector(to_unsigned(40, 21)); scr_cs <= '1';           -- miss in scr1
      sx_addr(2) <= std_logic_vector(to_unsigned(7, 21)); sx_cs(2) <= '1';         -- cached in scr1 only
      sx_addr(3) <= std_logic_vector(to_unsigned(21, 21)); sx_cs(3) <= '1';
      for k in 0 to 400 loop
         wait until rising_edge(clk);
         exit when main_ok = '1' and obj_ok = '1' and scr_ok = '1' and sx_ok = "11";
      end loop;
      assert main_ok = '1' and obj_ok = '1' and scr_ok = '1' and sx_ok = "11"
         report "five concurrent reads did not all finish" severity error;
      assert scr_data = x"23222120" report "scr1 @160 = " & to_hstring(scr_data) severity error;
      assert sx_data(2) = x"9F9E9D9C" report "scr2 @28 = " & to_hstring(sx_data(2)) severity error;
      assert sx_data(3) = x"D7D6D5D4" report "scr3 @84 = " & to_hstring(sx_data(3)) severity error;
      assert obj_data = x"83828180" report "obj tile 2 = " & to_hstring(obj_data) severity error;
      assert maxq >= 4 report "scroll buses not in flight together: " & integer'image(maxq) severity error;
      main_cs <= '0';
      -- the scroll engines hold cs between reads; every 32-bit word through each bus
      for k in 0 to 2 loop
         for a in 0 to 63 loop
            if k = 0 then
               scr_addr <= std_logic_vector(to_unsigned(a, 21));
            else
               sx_addr(k+1) <= std_logic_vector(to_unsigned(63 - a, 21));
            end if;
            wait until rising_edge(clk);
            loop
               exit when (k = 0 and scr_ok = '1') or (k > 0 and sx_ok(k+1) = '1');
               wait until rising_edge(clk);
            end loop;
            if k = 0 then
               assert scr_data = std_logic_vector(to_unsigned((16#80# + 4*a + 3) mod 256, 8)) &
                                 std_logic_vector(to_unsigned((16#80# + 4*a + 2) mod 256, 8)) &
                                 std_logic_vector(to_unsigned((16#80# + 4*a + 1) mod 256, 8)) &
                                 std_logic_vector(to_unsigned((16#80# + 4*a    ) mod 256, 8))
                  report "scr1 @" & integer'image(4*a) & " = " & to_hstring(scr_data) severity error;
            else
               assert sx_data(k+1) = std_logic_vector(to_unsigned((16#80# + 4*(63-a) + 3) mod 256, 8)) &
                                     std_logic_vector(to_unsigned((16#80# + 4*(63-a) + 2) mod 256, 8)) &
                                     std_logic_vector(to_unsigned((16#80# + 4*(63-a) + 1) mod 256, 8)) &
                                     std_logic_vector(to_unsigned((16#80# + 4*(63-a)    ) mod 256, 8))
                  report "scr" & integer'image(k+1) & " @" & integer'image(4*(63-a)) & " = " &
                         to_hstring(sx_data(k+1)) severity error;
            end if;
         end loop;
      end loop;
      scr_cs <= '0'; sx_cs <= "00";
      report "max reads in flight: " & integer'image(maxq);

      assert nwrites = 274 report "HyperRAM writes: " & integer'image(nwrites) & ", expected 274" severity error;
      report "tb_sf2_mem done";
      done <= true;
      wait;
   end process;
end architecture;
