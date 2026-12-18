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
                m_avm_readdatavalid_i => rdv, m_avm_waitrequest_i => wreq, error_o => err);

   -- Avalon memory: waitrequest every other cycle, read latency 12 cycles
   p_mem : process (clk)
      variable mem   : mem_t;
      variable t     : natural := 0;
      variable q_a   : natural;
      variable q_n   : natural := 0;
      variable q_at  : natural;
   begin
      if rising_edge(clk) then
         t := t + 1;
         rdv <= '0';
         if wr = '1' and wreq = '0' then
            mem(to_integer(unsigned(addr(21 downto 0)))) := wdata;
            nwrites <= nwrites + 1;
         end if;
         if rd = '1' and wreq = '0' then
            q_a := to_integer(unsigned(addr(21 downto 0))); q_n := to_integer(unsigned(bcnt)); q_at := t + 12;
         end if;
         if q_n > 0 and t >= q_at then
            rdata <= mem(q_a); rdv <= '1'; q_a := q_a + 1; q_n := q_n - 1;
         end if;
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

      assert err = '0' report "bridge timeout" severity error;
      assert nwrites = 64 report "HyperRAM writes: " & integer'image(nwrites) & ", expected 64" severity error;
      report "tb_sf2_mem done";
      done <= true;
      wait;
   end process;
end architecture;
