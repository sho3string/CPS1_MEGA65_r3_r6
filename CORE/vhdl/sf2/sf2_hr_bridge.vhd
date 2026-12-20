----------------------------------------------------------------------------------
-- Street Fighter II for MEGA65: first, simple HyperRAM path for jtcps1
--
-- Serves the 68000 program bus (main) and the two graphics buses (obj, scr)
-- from HyperRAM, and writes the words that the ROM loader delivers.
--
-- The 68000 reads through a 4 kB 2-way set-associative cache with 16-byte
-- lines (8-word burst refills), sized from the MAME trace (about 1.4 misses
-- per line).
--
-- V0.7 (step 4): graphics row adapters and several reads in flight.
-- jtcps1 reads a 16-pixel graphics row as two 32-bit halves (address bit 2 is
-- the half). Each obj/scr miss now reads the whole row, 4 words, in one burst
-- into a per-client row buffer, so the second half is a hit. The 68000 refill,
-- the obj row and the scr row can all be in flight at once (one each): reads
-- are issued in priority order 68000 > obj > scr, and a small queue records
-- which client each burst belongs to, since HyperRAM returns them in order.
-- Loader writes and the self-check only start with no read in flight.
--
-- 68000 cache, word address bits of main_addr:
--    [3:1] word in line, [10:4] set (128), [19:11] tag (9 bits)
-- A hit costs one clock: the tag check selects the way, the data BRAM is read
-- at the next edge, and main_ok then compares the stored address. Each set has
-- one LRU bit. Any loader write flushes the cache.
--
-- ROM self-check (debug): while loading, the bridge sums (word xor address) for
-- each region. When chk_start_i pulses (all files loaded), it reads both regions
-- back in 64-word bursts with the game held in reset, and reports the result on
-- chk_result_o (shown on the drive LED by mega65.vhd).
--
-- Bus rules (JTFRAME): a client holds *_cs and a stable address until *_ok.
-- *_ok is only high while the stored data belongs to the current address.
-- obj has no cs: it counts as always selected.
--
-- Word layout in HyperRAM (word addresses):
--    main: G_MAIN_BASE + byte address / 2, one word per read
--    gfx:  G_GFX_BASE  + byte address / 2, rows of 4 words (two 32-bit halves);
--          bits 15:0 of a half come from the lower address
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sf2_hr_bridge is
   generic (
      G_MAIN_BASE : natural;
      G_GFX_BASE  : natural
   );
   port (
      clk_i                 : in  std_logic;                     -- 96 MHz
      rst_i                 : in  std_logic;

      -- jtcps1 buses
      main_cs_i             : in  std_logic;                     -- clk48 domain, related clock
      main_addr_i           : in  std_logic_vector(21 downto 1);
      main_data_o           : out std_logic_vector(15 downto 0);
      main_ok_o             : out std_logic;
      obj_addr_i            : in  std_logic_vector(22 downto 2);
      obj_data_o            : out std_logic_vector(31 downto 0);
      obj_ok_o              : out std_logic;
      scr_cs_i              : in  std_logic;
      scr_addr_i            : in  std_logic_vector(22 downto 2);
      scr_data_o            : out std_logic_vector(31 downto 0);
      scr_ok_o              : out std_logic;

      -- ROM loader
      ld_valid_i            : in  std_logic;
      ld_addr_i             : in  std_logic_vector(21 downto 0);
      ld_data_i             : in  std_logic_vector(15 downto 0);
      ld_ready_o            : out std_logic;

      -- Avalon master towards avm_fifo
      m_avm_write_o         : out std_logic;
      m_avm_read_o          : out std_logic;
      m_avm_address_o       : out std_logic_vector(31 downto 0);
      m_avm_writedata_o     : out std_logic_vector(15 downto 0);
      m_avm_byteenable_o    : out std_logic_vector( 1 downto 0);
      m_avm_burstcount_o    : out std_logic_vector( 7 downto 0);
      m_avm_readdata_i      : in  std_logic_vector(15 downto 0);
      m_avm_readdatavalid_i : in  std_logic;
      m_avm_waitrequest_i   : in  std_logic;

      error_o               : out std_logic;                     -- a read timed out (sticky, debug)

      -- ROM self-check: after loading, read both regions back and compare checksums
      chk_start_i           : in  std_logic;                     -- pulse: loading has finished
      chk_busy_o            : out std_logic;                     -- hold the game in reset meanwhile
      chk_result_o          : out std_logic_vector(2 downto 0)   -- 000 not run, 001 running, 010 pass,
                                                                 -- 100 68000 ROM differs, 101 graphics differ
   );
end entity sf2_hr_bridge;

architecture synthesis of sf2_hr_bridge is

   constant C_MAIN   : std_logic_vector(1 downto 0) := "00";
   constant C_OBJ    : std_logic_vector(1 downto 0) := "01";
   constant C_SCR    : std_logic_vector(1 downto 0) := "10";

   -- Request side
   type req_state_t is (R_IDLE, R_READ, R_WRITE, R_CHK_REQ, R_CHK_RD, R_CHK_DATA);
   signal rstate     : req_state_t := R_IDLE;
   signal rclient    : std_logic_vector(1 downto 0) := C_MAIN;  -- client of the read being issued

   -- Return queue: client of each burst in flight, in issue order (at most 3)
   type q_t is array (0 to 3) of std_logic_vector(1 downto 0);
   signal q          : q_t := (others => C_MAIN);
   signal q_wr       : unsigned(1 downto 0) := (others => '0');
   signal q_rd       : unsigned(1 downto 0) := (others => '0');
   signal q_cnt      : unsigned(2 downto 0) := (others => '0');
   signal q_head     : std_logic_vector(1 downto 0);
   signal q_push     : std_logic;
   signal q_pop      : std_logic;
   signal beat       : unsigned(2 downto 0) := (others => '0');  -- beat within the burst at the head
   signal timeout    : unsigned(15 downto 0) := (others => '0');

   signal main_pend  : std_logic := '0';
   signal obj_pend   : std_logic := '0';
   signal scr_pend   : std_logic := '0';

   -- 68000 cache
   subtype tag_t   is std_logic_vector(8 downto 0);
   type tag_ram_t  is array (0 to 127) of tag_t;
   type data_ram_t is array (0 to 2047) of std_logic_vector(15 downto 0);
   signal tag0       : tag_ram_t := (others => (others => '0'));
   signal tag1       : tag_ram_t := (others => (others => '0'));
   signal val0       : std_logic_vector(0 to 127) := (others => '0');
   signal val1       : std_logic_vector(0 to 127) := (others => '0');
   signal lru        : std_logic_vector(0 to 127) := (others => '0');   -- way to replace next
   signal cdata      : data_ram_t;

   signal m_set      : natural range 0 to 127;
   signal m_tag      : tag_t;
   signal m_hit0     : std_logic;
   signal m_hit1     : std_logic;
   signal m_hit      : std_logic;
   signal rd_addr    : std_logic_vector(10 downto 0);
   signal rd_q       : std_logic_vector(15 downto 0);
   signal main_aq    : std_logic_vector(21 downto 1) := (others => '0');
   signal main_hq    : std_logic := '0';

   signal wr_en      : std_logic;
   signal wr_addr    : std_logic_vector(10 downto 0);
   signal fill_way   : std_logic := '0';
   signal fill_set   : natural range 0 to 127 := 0;
   signal fill_tag   : tag_t := (others => '0');
   signal flush      : std_logic;

   -- Graphics row buffers: 4 words, tag = row address (32-bit address without the half bit)
   type row_t is array (0 to 3) of std_logic_vector(15 downto 0);
   signal obj_row    : row_t := (others => (others => '0'));
   signal obj_tag    : std_logic_vector(22 downto 3) := (others => '0');
   signal obj_val    : std_logic := '0';
   signal obj_req    : std_logic_vector(22 downto 3) := (others => '0');
   signal scr_row    : row_t := (others => (others => '0'));
   signal scr_tag    : std_logic_vector(22 downto 3) := (others => '0');
   signal scr_val    : std_logic := '0';
   signal scr_req    : std_logic_vector(22 downto 3) := (others => '0');
   signal obj_hit    : std_logic;
   signal scr_hit    : std_logic;

   -- ROM self-check. Checksum = sum over all words of (data xor low 16 address bits), mod 2^32,
   -- so a word at the wrong address is caught as well as a wrong word.
   constant C_CHK_BURST : natural := 64;
   signal ld_sum_m   : unsigned(31 downto 0) := (others => '0');
   signal ld_sum_g   : unsigned(31 downto 0) := (others => '0');
   signal ld_cnt_m   : unsigned(21 downto 0) := (others => '0');
   signal ld_cnt_g   : unsigned(21 downto 0) := (others => '0');
   signal chk_pend   : std_logic := '0';
   signal chk_gfx    : std_logic := '0';                         -- region being checked
   signal chk_idx    : unsigned(21 downto 0) := (others => '0'); -- word index in the region
   signal chk_beat   : unsigned(6 downto 0) := (others => '0');
   signal chk_sum    : unsigned(31 downto 0) := (others => '0');
   signal chk_res    : std_logic_vector(2 downto 0) := "000";
   signal chk_xa_m   : unsigned(21 downto 0);                    -- HyperRAM word address being summed
   signal chk_xa_g   : unsigned(21 downto 0);

begin

   ---------------------------------------------------------------------------------------------
   -- 68000 cache lookup
   ---------------------------------------------------------------------------------------------

   m_set  <= to_integer(unsigned(main_addr_i(10 downto 4)));
   m_tag  <= main_addr_i(19 downto 11);
   m_hit0 <= val0(m_set) when tag0(m_set) = m_tag else '0';
   m_hit1 <= val1(m_set) when tag1(m_set) = m_tag else '0';
   m_hit  <= m_hit0 or m_hit1;

   q_head  <= q(to_integer(q_rd));
   rd_addr <= m_hit1 & main_addr_i(10 downto 1);
   wr_addr <= fill_way & std_logic_vector(to_unsigned(fill_set, 7)) & std_logic_vector(beat);
   wr_en   <= '1' when m_avm_readdatavalid_i = '1' and rstate /= R_CHK_DATA and q_head = C_MAIN else '0';
   flush   <= '1' when rstate = R_IDLE and q_cnt = 0 and ld_valid_i = '1' else '0';

   p_cache_ram : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if wr_en = '1' then
            cdata(to_integer(unsigned(wr_addr))) <= m_avm_readdata_i;
         end if;
         rd_q <= cdata(to_integer(unsigned(rd_addr)));
      end if;
   end process p_cache_ram;

   p_cache_hit : process (clk_i)
   begin
      if rising_edge(clk_i) then
         main_aq <= main_addr_i;
         main_hq <= main_cs_i and m_hit and not flush;
         if rst_i = '1' then
            main_hq <= '0';
         end if;
      end if;
   end process p_cache_hit;

   obj_hit  <= obj_val when obj_tag = obj_addr_i(22 downto 3) else '0';
   scr_hit  <= scr_val when scr_tag = scr_addr_i(22 downto 3) else '0';

   main_ok_o   <= main_cs_i and main_hq when main_aq = main_addr_i else '0';
   obj_ok_o    <= obj_hit;
   scr_ok_o    <= scr_cs_i and scr_hit;
   main_data_o <= rd_q;
   obj_data_o  <= obj_row(3) & obj_row(2) when obj_addr_i(2) = '1' else obj_row(1) & obj_row(0);
   scr_data_o  <= scr_row(3) & scr_row(2) when scr_addr_i(2) = '1' else scr_row(1) & scr_row(0);

   m_avm_byteenable_o <= "11";
   chk_result_o       <= chk_res;
   chk_busy_o         <= '1' when chk_res = "001" else '0';
   chk_xa_m           <= to_unsigned(G_MAIN_BASE, 22) + chk_idx;
   chk_xa_g           <= to_unsigned(G_GFX_BASE, 22) + chk_idx;

   q_push <= '1' when rstate = R_READ and m_avm_waitrequest_i = '0' else '0';
   q_pop  <= '1' when m_avm_readdatavalid_i = '1' and rstate /= R_CHK_DATA and q_cnt /= 0 and
                      ((q_head = C_MAIN and beat = 7) or (q_head /= C_MAIN and beat = 3)) else '0';

   p_fsm : process (clk_i)
   begin
      if rising_edge(clk_i) then
         ld_ready_o <= '0';

         if main_cs_i = '1' and m_hit = '1' then
            lru(m_set) <= m_hit0;                  -- replace the other way next time
         end if;

         if chk_start_i = '1' then
            chk_pend <= '1';
         end if;

         ------------------------------------------------------------------------------------
         -- Return side: data of the burst at the head of the queue
         ------------------------------------------------------------------------------------
         if m_avm_readdatavalid_i = '1' and rstate /= R_CHK_DATA and q_cnt /= 0 then
            beat <= beat + 1;
            case q_head is
               when C_MAIN =>                     -- the word goes to cdata (p_cache_ram)
                  if beat = 7 then
                     beat <= (others => '0');
                     if fill_way = '0' then
                        tag0(fill_set) <= fill_tag;
                        val0(fill_set) <= '1';
                     else
                        tag1(fill_set) <= fill_tag;
                        val1(fill_set) <= '1';
                     end if;
                     lru(fill_set) <= not fill_way;
                     main_pend     <= '0';
                  end if;
               when C_OBJ =>
                  obj_row(to_integer(beat(1 downto 0))) <= m_avm_readdata_i;
                  if beat = 0 then
                     obj_val <= '0';               -- the buffer is being overwritten
                  end if;
                  if beat = 3 then
                     beat     <= (others => '0');
                     obj_tag  <= obj_req;
                     obj_val  <= '1';
                     obj_pend <= '0';
                  end if;
               when others =>
                  scr_row(to_integer(beat(1 downto 0))) <= m_avm_readdata_i;
                  if beat = 0 then
                     scr_val <= '0';
                  end if;
                  if beat = 3 then
                     beat     <= (others => '0');
                     scr_tag  <= scr_req;
                     scr_val  <= '1';
                     scr_pend <= '0';
                  end if;
            end case;
         end if;

         -- Timeout: a burst in flight that gets no data for 65536 clocks (debug LED)
         if q_cnt = 0 or m_avm_readdatavalid_i = '1' then
            timeout <= (others => '0');
         elsif timeout /= x"FFFF" then
            timeout <= timeout + 1;
         else
            error_o <= '1';
         end if;

         ------------------------------------------------------------------------------------
         -- Request side
         ------------------------------------------------------------------------------------
         if rst_i = '0' then
         case rstate is
            when R_IDLE =>
               m_avm_write_o <= '0';
               m_avm_read_o  <= '0';

               if ld_valid_i = '1' and q_cnt = 0 then
                  val0               <= (others => '0');    -- ROM contents change: flush the cache
                  val1               <= (others => '0');
                  obj_val            <= '0';
                  scr_val            <= '0';
                  m_avm_write_o      <= '1';
                  m_avm_address_o    <= x"00" & "00" & ld_addr_i;
                  m_avm_writedata_o  <= ld_data_i;
                  m_avm_burstcount_o <= x"01";
                  ld_ready_o         <= '1';                -- taken: the loader drops ld_valid
                  if unsigned(ld_addr_i) >= G_GFX_BASE then
                     ld_sum_g <= ld_sum_g + unsigned(ld_data_i xor ld_addr_i(15 downto 0));
                     ld_cnt_g <= ld_cnt_g + 1;
                  else
                     ld_sum_m <= ld_sum_m + unsigned(ld_data_i xor ld_addr_i(15 downto 0));
                     ld_cnt_m <= ld_cnt_m + 1;
                  end if;
                  rstate             <= R_WRITE;
               elsif ld_valid_i = '1' then
                  null;                                     -- wait for the reads in flight
               elsif chk_pend = '1' then
                  if q_cnt = 0 then
                     chk_pend <= '0';
                     chk_res  <= "001";
                     chk_gfx  <= '0';
                     chk_idx  <= (others => '0');
                     chk_sum  <= (others => '0');
                     rstate   <= R_CHK_REQ;
                  end if;
               elsif main_cs_i = '1' and m_hit = '0' and main_pend = '0' then
                  -- refill the line into the least recently used way (an invalid way first)
                  if val0(m_set) = '0' then
                     fill_way <= '0';
                  elsif val1(m_set) = '0' then
                     fill_way <= '1';
                  else
                     fill_way <= lru(m_set);
                  end if;
                  fill_set           <= m_set;
                  fill_tag           <= m_tag;
                  rclient            <= C_MAIN;
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_MAIN_BASE, 32) +
                                                         unsigned(std_logic_vector'(main_addr_i(19 downto 4) & "000")));
                  m_avm_burstcount_o <= x"08";
                  main_pend          <= '1';
                  rstate             <= R_READ;
               elsif obj_hit = '0' and obj_pend = '0' then
                  rclient            <= C_OBJ;
                  obj_req            <= obj_addr_i(22 downto 3);
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_GFX_BASE, 32) +
                                                         unsigned(std_logic_vector'(obj_addr_i(22 downto 3) & "00")));
                  m_avm_burstcount_o <= x"04";
                  obj_pend           <= '1';
                  rstate             <= R_READ;
               elsif scr_cs_i = '1' and scr_hit = '0' and scr_pend = '0' then
                  rclient            <= C_SCR;
                  scr_req            <= scr_addr_i(22 downto 3);
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_GFX_BASE, 32) +
                                                         unsigned(std_logic_vector'(scr_addr_i(22 downto 3) & "00")));
                  m_avm_burstcount_o <= x"04";
                  scr_pend           <= '1';
                  rstate             <= R_READ;
               end if;

            when R_READ =>
               if m_avm_waitrequest_i = '0' then
                  m_avm_read_o <= '0';
                  if rclient = C_MAIN then
                     -- the line is invalid while it is being written
                     if fill_way = '0' then
                        val0(fill_set) <= '0';
                     else
                        val1(fill_set) <= '0';
                     end if;
                  end if;
                  rstate <= R_IDLE;
               end if;

            when R_WRITE =>
               if m_avm_waitrequest_i = '0' then
                  m_avm_write_o <= '0';
                  rstate        <= R_IDLE;
               end if;

            when R_CHK_REQ =>
               if chk_gfx = '0' and chk_idx >= ld_cnt_m then
                  if chk_sum /= ld_sum_m then
                     chk_res <= "100";
                     rstate  <= R_IDLE;
                  else
                     chk_gfx <= '1';
                     chk_idx <= (others => '0');
                     chk_sum <= (others => '0');
                  end if;
               elsif chk_gfx = '1' and chk_idx >= ld_cnt_g then
                  if chk_sum /= ld_sum_g then
                     chk_res <= "101";
                  else
                     chk_res <= "010";
                  end if;
                  rstate <= R_IDLE;
               else
                  m_avm_read_o       <= '1';
                  if chk_gfx = '0' then
                     m_avm_address_o <= std_logic_vector(to_unsigned(G_MAIN_BASE, 32) + chk_idx);
                  else
                     m_avm_address_o <= std_logic_vector(to_unsigned(G_GFX_BASE, 32) + chk_idx);
                  end if;
                  m_avm_burstcount_o <= std_logic_vector(to_unsigned(C_CHK_BURST, 8));
                  chk_beat           <= (others => '0');
                  rstate             <= R_CHK_RD;
               end if;

            when R_CHK_RD =>
               if m_avm_waitrequest_i = '0' then
                  m_avm_read_o <= '0';
                  rstate       <= R_CHK_DATA;
               end if;

            when R_CHK_DATA =>
               if m_avm_readdatavalid_i = '1' then
                  chk_beat <= chk_beat + 1;
                  chk_idx  <= chk_idx + 1;
                  -- the last burst can run past the end of the file: those words don't count
                  if (chk_gfx = '0' and chk_idx < ld_cnt_m) or (chk_gfx = '1' and chk_idx < ld_cnt_g) then
                     if chk_gfx = '0' then
                        chk_sum <= chk_sum + (unsigned(m_avm_readdata_i) xor chk_xa_m(15 downto 0));
                     else
                        chk_sum <= chk_sum + (unsigned(m_avm_readdata_i) xor chk_xa_g(15 downto 0));
                     end if;
                  end if;
                  if chk_beat = C_CHK_BURST - 1 then
                     rstate <= R_CHK_REQ;
                  end if;
               end if;
         end case;
         end if;

         -- Return queue bookkeeping
         if q_push = '1' then
            q(to_integer(q_wr)) <= rclient;
            q_wr <= q_wr + 1;
         end if;
         if q_pop = '1' then
            q_rd <= q_rd + 1;
         end if;
         if q_push = '1' and q_pop = '0' then
            q_cnt <= q_cnt + 1;
         elsif q_push = '0' and q_pop = '1' then
            q_cnt <= q_cnt - 1;
         end if;

         -- HyperRAM reset. Bursts already in flight still return their data, so the
         -- queue keeps running; only the request side and the cached data are reset.
         if rst_i = '1' then
            rstate        <= R_IDLE;
            m_avm_write_o <= '0';
            m_avm_read_o  <= '0';
            val0          <= (others => '0');
            val1          <= (others => '0');
            obj_val       <= '0';
            scr_val       <= '0';
            error_o       <= '0';
            if rstate = R_READ and m_avm_waitrequest_i = '1' then
               -- the read was not taken: nothing will come back for it
               case rclient is
                  when C_MAIN => main_pend <= '0';
                  when C_OBJ  => obj_pend  <= '0';
                  when others => scr_pend  <= '0';
               end case;
            end if;
            if chk_res = "001" then
               chk_res  <= "000";                  -- a check cut short by a reset: run it again
               chk_pend <= '1';
            end if;
         end if;
      end if;
   end process p_fsm;

end architecture synthesis;
