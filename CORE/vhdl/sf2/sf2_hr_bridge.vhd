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
-- Loader writes only start with no read in flight.
--
-- V0.8: scr rows are 8 words (32 pixels). The scroll engine reads a 32x32
-- tile row as four 32-bit pieces and has only 8 pixel clocks between them,
-- too short for a HyperRAM round trip, so the whole row comes in one burst.
-- 8x8 and 16x16 rows waste up to 4 words per miss (about 5% more traffic).
--
-- V0.10: the scr row buffer is now a 64-row direct-mapped cache. Tile rows
-- repeat a lot within a line (blank text tiles, sky, ground textures), and
-- every hit is a HyperRAM read the sprites don't have to wait behind.
--
-- 68000 cache, word address bits of main_addr:
--    [3:1] word in line, [10:4] set (128), [19:11] tag (9 bits)
-- A hit costs one clock: the tag check selects the way, the data BRAM is read
-- at the next edge, and main_ok then compares the stored address. Each set has
-- one LRU bit. Any loader write flushes the cache.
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
      m_avm_waitrequest_i   : in  std_logic
   );
end entity sf2_hr_bridge;

architecture synthesis of sf2_hr_bridge is

   constant C_MAIN   : std_logic_vector(1 downto 0) := "00";
   constant C_OBJ    : std_logic_vector(1 downto 0) := "01";
   constant C_SCR    : std_logic_vector(1 downto 0) := "10";

   -- Request side
   type req_state_t is (R_IDLE, R_READ, R_WRITE);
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
   -- scr row cache: 64 rows of 8 words (a 32x32 tile row is four 32-bit reads,
   -- address bits 3:2), direct mapped. Data in a 256 x 32 bit BRAM.
   subtype scr_tag_t is std_logic_vector(22 downto 4);
   type scr_tags_t is array (0 to 63) of scr_tag_t;
   type scr_ram_t is array (0 to 255) of std_logic_vector(31 downto 0);
   signal scr_tags   : scr_tags_t := (others => (others => '0'));
   signal scr_val    : std_logic_vector(0 to 63) := (others => '0');
   signal scr_ram    : scr_ram_t;
   signal scr_req    : scr_tag_t := (others => '0');
   signal scr_fidx   : natural range 0 to 63 := 0;               -- entry being filled
   signal scr_idx    : natural range 0 to 63;                    -- entry of the current address
   signal scr_q      : std_logic_vector(31 downto 0);
   signal scr_aq     : std_logic_vector(22 downto 2) := (others => '0');
   signal scr_hq     : std_logic := '0';
   signal scr_lo     : std_logic_vector(15 downto 0) := (others => '0');
   signal scr_we     : std_logic;
   signal obj_hit    : std_logic;
   signal scr_hit    : std_logic;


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
   wr_en   <= '1' when m_avm_readdatavalid_i = '1' and q_head = C_MAIN else '0';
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
   -- index: low row bits folded with the next ones (tile codes and row numbers)
   scr_idx  <= to_integer(unsigned(scr_addr_i(9 downto 4)) xor unsigned(scr_addr_i(15 downto 10)));
   scr_hit  <= scr_val(scr_idx) when scr_tags(scr_idx) = scr_addr_i(22 downto 4) else '0';
   scr_we   <= '1' when m_avm_readdatavalid_i = '1' and q_cnt /= 0 and q_head = C_SCR and beat(0) = '1' else '0';

   p_scr_ram : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if scr_we = '1' then
            scr_ram(scr_fidx * 4 + to_integer(beat(2 downto 1))) <= m_avm_readdata_i & scr_lo;
         end if;
         scr_q  <= scr_ram(scr_idx * 4 + to_integer(unsigned(scr_addr_i(3 downto 2))));
         scr_aq <= scr_addr_i;
         scr_hq <= scr_cs_i and scr_hit and not flush;
         if rst_i = '1' then
            scr_hq <= '0';
         end if;
      end if;
   end process p_scr_ram;

   main_ok_o   <= main_cs_i and main_hq when main_aq = main_addr_i else '0';
   obj_ok_o    <= obj_hit;
   scr_ok_o    <= scr_cs_i and scr_hq when scr_aq = scr_addr_i else '0';
   main_data_o <= rd_q;
   obj_data_o  <= obj_row(3) & obj_row(2) when obj_addr_i(2) = '1' else obj_row(1) & obj_row(0);
   scr_data_o  <= scr_q;

   m_avm_byteenable_o <= "11";

   q_push <= '1' when rstate = R_READ and m_avm_waitrequest_i = '0' else '0';
   q_pop  <= '1' when m_avm_readdatavalid_i = '1' and q_cnt /= 0 and
                      ((q_head /= C_OBJ and beat = 7) or (q_head = C_OBJ and beat = 3)) else '0';

   p_fsm : process (clk_i)
   begin
      if rising_edge(clk_i) then
         ld_ready_o <= '0';

         if main_cs_i = '1' and m_hit = '1' then
            lru(m_set) <= m_hit0;                  -- replace the other way next time
         end if;

         ------------------------------------------------------------------------------------
         -- Return side: data of the burst at the head of the queue
         ------------------------------------------------------------------------------------
         if m_avm_readdatavalid_i = '1' and q_cnt /= 0 then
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
                  scr_lo <= m_avm_readdata_i;     -- even beat: low word of the pair (p_scr_ram)
                  if beat = 7 then
                     beat                <= (others => '0');
                     scr_tags(scr_fidx)  <= scr_req;
                     scr_val(scr_fidx)   <= '1';
                     scr_pend            <= '0';
                  end if;
            end case;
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
                  scr_val            <= (others => '0');
                  m_avm_write_o      <= '1';
                  m_avm_address_o    <= x"00" & "00" & ld_addr_i;
                  m_avm_writedata_o  <= ld_data_i;
                  m_avm_burstcount_o <= x"01";
                  ld_ready_o         <= '1';                -- taken: the loader drops ld_valid
                  rstate             <= R_WRITE;
               elsif ld_valid_i = '1' then
                  null;                                     -- wait for the reads in flight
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
                  scr_req            <= scr_addr_i(22 downto 4);
                  scr_fidx           <= scr_idx;
                  scr_val(scr_idx)   <= '0';             -- the entry is invalid while it is filled
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_GFX_BASE, 32) +
                                                         unsigned(std_logic_vector'(scr_addr_i(22 downto 4) & "000")));
                  m_avm_burstcount_o <= x"08";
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
            scr_val       <= (others => '0');
            if rstate = R_READ and m_avm_waitrequest_i = '1' then
               -- the read was not taken: nothing will come back for it
               case rclient is
                  when C_MAIN => main_pend <= '0';
                  when C_OBJ  => obj_pend  <= '0';
                  when others => scr_pend  <= '0';
               end case;
            end if;
         end if;
      end if;
   end process p_fsm;

end architecture synthesis;
