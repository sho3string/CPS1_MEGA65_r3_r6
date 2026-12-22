----------------------------------------------------------------------------------
-- Street Fighter II for MEGA65: first, simple HyperRAM path for jtcps1
--
-- Serves the 68000 program bus (main) and the two graphics buses (obj, scr)
-- from HyperRAM, and writes the words that the ROM loader delivers.
--
-- The 68000 reads through a 32 kB 4-way set-associative cache with 16-byte
-- lines (8-word burst refills), round-robin replacement (V0.14; was 4 kB
-- 2-way). MAME trace of the attract mode: 0.06 misses per line on average
-- (4 kB: 1.41).
--
-- V0.7 (step 4): graphics row adapters and several reads in flight.
-- jtcps1 reads a 16-pixel graphics row as two 32-bit halves (address bit 2 is
-- the half). Each obj/scr miss now reads the whole row, 4 words, in one burst
-- into a per-client row buffer, so the second half is a hit. The 68000 refill,
-- the obj row and the scr row can all be in flight at once (one each): reads
-- are issued in priority order 68000 > obj > scr (V0.14, see below), and a small queue records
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
-- V0.12: obj tile cache. The sprite engine reads one 16-pixel row per tile per
-- line, and each read was a HyperRAM round trip; on busy lines the engine ran
-- out of time and the last sprites drawn (the HUD timer) went missing. Now a
-- miss reads the whole 16x16 tile (64 words) into a 256-tile cache, so the
-- same tile on the next 15 lines is a hit. obj_ok follows one clock after an
-- address change (the engine already waits a cycle after a new address).
--
-- V0.14: the 68000 goes first again (68000 > obj > scr), and its cache is
-- 32 kB. The CPS-A video DMA (tile map rows, row scroll, object table) takes
-- the 68000 bus every line through BR/BG, and the 68000 only grants the bus
-- after its current access. A 68000 stuck on a HyperRAM miss delays that DMA,
-- and the scroll layers then use stale row data (the lines in Guile's sky,
-- which uses row scroll). Fewer and faster 68000 misses fix that.
--
-- V0.15: the real cause of the lines in Guile's sky. jtcps1 drew scroll1,
-- scroll2 and scroll3 one after the other with one tile engine that waits for
-- every ROM read, and aborts at the start of the next line. Lines with many
-- different tiles (HUD text over the detailed clouds) ran out of time and kept
-- parts of an old line. Now each layer has its own tile engine (jtcps1_scroll)
-- and its own bus here: scr1 (scroll1), scr2, scr3, each with a 64-row cache
-- and one burst in flight, so up to five bursts (68000, obj, three scr) are
-- queued at once and the round trips overlap. Order: 68000 > obj > scr1 >
-- scr2 > scr3.
--
-- V0.11 (superseded): graphics before the 68000 (obj > scr > 68000). The game logic runs
-- right after vblank, so the 68000 misses most while the top lines are drawn,
-- and those lines had sprite streaks. Graphics have a hard deadline per line;
-- the 68000 just waits on DTACK (JTFRAME recovers the lost cycles), and it
-- waits for at most one obj and one scr burst.
--
-- 68000 cache, word address bits of main_addr:
--    [3:1] word in line, [12:4] set (512), [20:13] tag (8 bits: 2 MB of program,
--    Champion Edition and Hyper Fighting use 1.5 MB)
-- A hit costs one clock: the tag check selects the way, the data BRAM is read
-- at the next edge, and main_ok then compares the stored address. Any loader
-- write flushes the cache.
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
      scr_cs_i              : in  std_logic;                     -- scroll1
      scr_addr_i            : in  std_logic_vector(22 downto 2);
      scr_data_o            : out std_logic_vector(31 downto 0);
      scr_ok_o              : out std_logic;
      scr2_cs_i             : in  std_logic;                     -- scroll2
      scr2_addr_i           : in  std_logic_vector(22 downto 2);
      scr2_data_o           : out std_logic_vector(31 downto 0);
      scr2_ok_o             : out std_logic;
      scr3_cs_i             : in  std_logic;                     -- scroll3
      scr3_addr_i           : in  std_logic_vector(22 downto 2);
      scr3_data_o           : out std_logic_vector(31 downto 0);
      scr3_ok_o             : out std_logic;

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

   -- Client of a burst: 68000, obj, or scroll layer k (C_SCR + k)
   constant C_MAIN   : std_logic_vector(2 downto 0) := "000";
   constant C_OBJ    : std_logic_vector(2 downto 0) := "001";
   constant C_SCR1   : std_logic_vector(2 downto 0) := "100";
   constant C_SCR2   : std_logic_vector(2 downto 0) := "101";
   constant C_SCR3   : std_logic_vector(2 downto 0) := "110";

   -- Request side
   type req_state_t is (R_IDLE, R_READ, R_WRITE);
   signal rstate     : req_state_t := R_IDLE;
   signal rclient    : std_logic_vector(2 downto 0) := C_MAIN;  -- client of the read being issued

   -- Return queue: client of each burst in flight, in issue order (at most 5)
   type q_t is array (0 to 7) of std_logic_vector(2 downto 0);
   signal q          : q_t := (others => C_MAIN);
   signal q_wr       : unsigned(2 downto 0) := (others => '0');
   signal q_rd       : unsigned(2 downto 0) := (others => '0');
   signal q_cnt      : unsigned(3 downto 0) := (others => '0');
   signal q_head     : std_logic_vector(2 downto 0);
   signal q_push     : std_logic;
   signal q_pop      : std_logic;
   signal beat       : unsigned(5 downto 0) := (others => '0');  -- beat within the burst at the head

   signal main_pend  : std_logic := '0';
   signal obj_pend   : std_logic := '0';

   -- 68000 cache
   -- 32 kB, 4 ways x 512 sets x 16-byte lines, round-robin replacement
   subtype tag_t   is std_logic_vector(7 downto 0);
   type tag_ram_t  is array (0 to 511) of tag_t;
   type val_t      is array (0 to 3) of std_logic_vector(0 to 511);
   type rr_ram_t   is array (0 to 511) of unsigned(1 downto 0);
   type data_ram_t is array (0 to 16383) of std_logic_vector(15 downto 0);
   signal val        : val_t := (others => (others => '0'));
   signal rr         : rr_ram_t := (others => (others => '0'));        -- way to replace next
   signal cdata      : data_ram_t;

   signal m_set      : natural range 0 to 511;
   signal m_tag      : tag_t;
   signal m_hitv     : std_logic_vector(0 to 3);
   signal m_way      : unsigned(1 downto 0);
   signal m_hit      : std_logic;
   signal rd_addr    : std_logic_vector(13 downto 0);
   signal rd_q       : std_logic_vector(15 downto 0);
   signal main_aq    : std_logic_vector(21 downto 1) := (others => '0');
   signal main_hq    : std_logic := '0';

   signal wr_en      : std_logic;
   signal wr_addr    : std_logic_vector(13 downto 0);
   signal fill_way   : unsigned(1 downto 0) := (others => '0');
   signal fill_set   : natural range 0 to 511 := 0;
   signal fill_tag   : tag_t := (others => '0');
   signal flush      : std_logic;

   -- obj tile cache: 256 whole 16x16 tiles (16 rows x 4 words = 64 words), direct
   -- mapped on the tile code (obj_addr 22:7). Data in an 8192 x 32 bit BRAM:
   -- entry * 32 + row (obj_addr 6:3) * 2 + half (obj_addr 2).
   subtype obj_tag_t is std_logic_vector(22 downto 7);
   type obj_tags_t is array (0 to 255) of obj_tag_t;
   type obj_ram_t is array (0 to 8191) of std_logic_vector(31 downto 0);
   signal obj_tags   : obj_tags_t := (others => (others => '0'));
   signal obj_val    : std_logic_vector(0 to 255) := (others => '0');
   signal obj_ram    : obj_ram_t;
   signal obj_req    : obj_tag_t := (others => '0');
   signal obj_fidx   : natural range 0 to 255 := 0;              -- entry being filled
   signal obj_idx    : natural range 0 to 255;                   -- entry of the current address
   signal obj_q      : std_logic_vector(31 downto 0);
   signal obj_aq     : std_logic_vector(22 downto 2) := (others => '0');
   signal obj_hq     : std_logic := '0';
   signal obj_lo     : std_logic_vector(15 downto 0) := (others => '0');
   signal obj_we     : std_logic;
   -- scr row caches, one per scroll layer: 64 rows of 8 words (a 32x32 tile
   -- row is four 32-bit reads, address bits 3:2), direct mapped. Data in a
   -- 256 x 32 bit BRAM per layer: entry * 4 + addr(3:2). Tags in LUT RAM.
   constant C_SCR_N  : natural := 64;
   subtype scr_tag_t is std_logic_vector(22 downto 4);
   subtype scr_addr_t is std_logic_vector(22 downto 2);
   type scr_tags_t is array (0 to C_SCR_N-1) of scr_tag_t;
   type scr_val3_t is array (0 to 2) of std_logic_vector(0 to C_SCR_N-1);
   type scr_ram_t is array (0 to C_SCR_N*4-1) of std_logic_vector(31 downto 0);
   type scr_tag3_t is array (0 to 2) of scr_tag_t;
   type scr_addr3_t is array (0 to 2) of scr_addr_t;
   type scr_idx3_t is array (0 to 2) of natural range 0 to C_SCR_N-1;
   type scr_word3_t is array (0 to 2) of std_logic_vector(31 downto 0);
   signal scr_val    : scr_val3_t := (others => (others => '0'));
   signal scr_req    : scr_tag3_t := (others => (others => '0'));
   signal scr_fidx   : scr_idx3_t := (others => 0);              -- entry being filled
   signal scr_pend   : std_logic_vector(0 to 2) := (others => '0');
   signal scr_cs     : std_logic_vector(0 to 2);
   signal scr_addr   : scr_addr3_t;
   signal scr_idx    : scr_idx3_t;                               -- entry of the current address
   signal scr_hit    : std_logic_vector(0 to 2);
   signal scr_ok     : std_logic_vector(0 to 2);
   signal scr_q      : scr_word3_t;
   signal scr_lo     : std_logic_vector(15 downto 0) := (others => '0');
   signal obj_hit    : std_logic;


begin

   ---------------------------------------------------------------------------------------------
   -- 68000 cache lookup
   ---------------------------------------------------------------------------------------------

   m_set  <= to_integer(unsigned(main_addr_i(12 downto 4)));
   m_tag  <= main_addr_i(20 downto 13);
   -- One LUT RAM per way, each written in its own process. As one array written in p_fsm,
   -- Vivado built the tags from 16384 registers and could not route them.
   -- The tag is written with the last beat of a refill, when p_fsm sets the valid bit.
   g_hit : for w in 0 to 3 generate
      signal way_tags : tag_ram_t := (others => (others => '0'));
      attribute ram_style : string;
      attribute ram_style of way_tags : signal is "distributed";
   begin
      m_hitv(w) <= val(w)(m_set) when way_tags(m_set) = m_tag else '0';

      p_way_tags : process (clk_i)
      begin
         if rising_edge(clk_i) then
            if m_avm_readdatavalid_i = '1' and q_cnt /= 0 and q_head = C_MAIN and beat = 7 and
               to_integer(fill_way) = w then
               way_tags(fill_set) <= fill_tag;
            end if;
         end if;
      end process p_way_tags;
   end generate g_hit;
   m_hit  <= m_hitv(0) or m_hitv(1) or m_hitv(2) or m_hitv(3);
   m_way  <= "01" when m_hitv(1) = '1' else
             "10" when m_hitv(2) = '1' else
             "11" when m_hitv(3) = '1' else "00";

   q_head  <= q(to_integer(q_rd));
   rd_addr <= std_logic_vector(m_way) & main_addr_i(12 downto 1);
   wr_addr <= std_logic_vector(fill_way) & std_logic_vector(to_unsigned(fill_set, 9)) & std_logic_vector(beat(2 downto 0));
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

   obj_idx  <= to_integer(unsigned(obj_addr_i(14 downto 7)) xor unsigned(obj_addr_i(22 downto 15)));
   obj_hit  <= obj_val(obj_idx) when obj_tags(obj_idx) = obj_addr_i(22 downto 7) else '0';
   obj_we   <= '1' when m_avm_readdatavalid_i = '1' and q_cnt /= 0 and q_head = C_OBJ and beat(0) = '1' else '0';

   p_obj_ram : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if obj_we = '1' then
            obj_ram(obj_fidx * 32 + to_integer(beat(5 downto 1))) <= m_avm_readdata_i & obj_lo;
         end if;
         obj_q  <= obj_ram(obj_idx * 32 + to_integer(unsigned(obj_addr_i(6 downto 2))));
         obj_aq <= obj_addr_i;
         obj_hq <= obj_hit and not flush;
         if rst_i = '1' then
            obj_hq <= '0';
         end if;
      end if;
   end process p_obj_ram;
   ---------------------------------------------------------------------------------------------
   -- scr row caches, one per scroll layer
   ---------------------------------------------------------------------------------------------

   scr_cs(0) <= scr_cs_i;   scr_addr(0) <= scr_addr_i;
   scr_cs(1) <= scr2_cs_i;  scr_addr(1) <= scr2_addr_i;
   scr_cs(2) <= scr3_cs_i;  scr_addr(2) <= scr3_addr_i;

   g_scr : for k in 0 to 2 generate
      signal ram : scr_ram_t;
      signal we  : std_logic;
      signal aq  : scr_addr_t := (others => '0');
      signal hq  : std_logic := '0';
      signal tags : scr_tags_t := (others => (others => '0'));
      signal tag_we : std_logic;
   begin
      -- index: low row bits folded with the next ones (tile codes and row numbers)
      scr_idx(k) <= to_integer(unsigned(scr_addr(k)(9 downto 4)) xor unsigned(scr_addr(k)(15 downto 10)));
      scr_hit(k) <= scr_val(k)(scr_idx(k)) when tags(scr_idx(k)) = scr_addr(k)(22 downto 4) else '0';
      we         <= '1' when m_avm_readdatavalid_i = '1' and q_cnt /= 0 and
                             q_head = std_logic_vector(unsigned(C_SCR1) + k) and beat(0) = '1' else '0';
      -- the tag is written with the last beat of the fill (p_fsm sets the valid bit)
      tag_we     <= '1' when we = '1' and beat(2 downto 0) = "111" else '0';

      p_tags : process (clk_i)
      begin
         if rising_edge(clk_i) then
            if tag_we = '1' then
               tags(scr_fidx(k)) <= scr_req(k);
            end if;
         end if;
      end process p_tags;

      p_ram : process (clk_i)
      begin
         if rising_edge(clk_i) then
            if we = '1' then
               ram(scr_fidx(k) * 4 + to_integer(beat(2 downto 1))) <= m_avm_readdata_i & scr_lo;
            end if;
            scr_q(k) <= ram(scr_idx(k) * 4 + to_integer(unsigned(scr_addr(k)(3 downto 2))));
            aq       <= scr_addr(k);
            hq       <= scr_cs(k) and scr_hit(k) and not flush;
            if rst_i = '1' then
               hq <= '0';
            end if;
         end if;
      end process p_ram;

      scr_ok(k) <= scr_cs(k) and hq when aq = scr_addr(k) else '0';
   end generate g_scr;

   main_ok_o   <= main_cs_i and main_hq when main_aq = main_addr_i else '0';
   obj_ok_o    <= obj_hq when obj_aq = obj_addr_i else '0';
   scr_ok_o    <= scr_ok(0);
   scr2_ok_o   <= scr_ok(1);
   scr3_ok_o   <= scr_ok(2);
   main_data_o <= rd_q;
   obj_data_o  <= obj_q;
   scr_data_o  <= scr_q(0);
   scr2_data_o <= scr_q(1);
   scr3_data_o <= scr_q(2);

   m_avm_byteenable_o <= "11";

   q_push <= '1' when rstate = R_READ and m_avm_waitrequest_i = '0' else '0';
   q_pop  <= '1' when m_avm_readdatavalid_i = '1' and q_cnt /= 0 and
                      ((q_head /= C_OBJ and beat = 7) or (q_head = C_OBJ and beat = 63)) else '0';

   p_fsm : process (clk_i)
   begin
      if rising_edge(clk_i) then
         ld_ready_o <= '0';


         ------------------------------------------------------------------------------------
         -- Return side: data of the burst at the head of the queue
         ------------------------------------------------------------------------------------
         if m_avm_readdatavalid_i = '1' and q_cnt /= 0 then
            beat <= beat + 1;
            case q_head is
               when C_MAIN =>                     -- the word goes to cdata (p_cache_ram)
                  if beat = 7 then
                     beat <= (others => '0');
                     val (to_integer(fill_way))(fill_set) <= '1';
                     main_pend     <= '0';
                  end if;
               when C_OBJ =>
                  obj_lo <= m_avm_readdata_i;     -- even beat: low word of the pair (p_obj_ram)
                  if beat = 63 then
                     beat                <= (others => '0');
                     obj_tags(obj_fidx)  <= obj_req;
                     obj_val(obj_fidx)   <= '1';
                     obj_pend            <= '0';
                  end if;
               when others =>                     -- scroll layer q_head(1:0)
                  scr_lo <= m_avm_readdata_i;     -- even beat: low word of the pair (g_scr)
                  if beat = 7 then
                     beat <= (others => '0');
                     for k in 0 to 2 loop
                        if to_integer(unsigned(q_head(1 downto 0))) = k then
                           scr_val(k)(scr_fidx(k))  <= '1';
                           scr_pend(k)              <= '0';
                        end if;
                     end loop;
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
                  val                <= (others => (others => '0'));   -- ROM contents change: flush
                  obj_val            <= (others => '0');
                  scr_val            <= (others => (others => '0'));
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
                  -- an invalid way first, else round robin
                  if val(0)(m_set) = '0' then
                     fill_way <= "00";
                  elsif val(1)(m_set) = '0' then
                     fill_way <= "01";
                  elsif val(2)(m_set) = '0' then
                     fill_way <= "10";
                  elsif val(3)(m_set) = '0' then
                     fill_way <= "11";
                  else
                     fill_way   <= rr(m_set);
                     rr(m_set)  <= rr(m_set) + 1;
                  end if;
                  fill_set           <= m_set;
                  fill_tag           <= m_tag;
                  rclient            <= C_MAIN;
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_MAIN_BASE, 32) +
                                                         unsigned(std_logic_vector'(main_addr_i(20 downto 4) & "000")));
                  m_avm_burstcount_o <= x"08";
                  main_pend          <= '1';
                  rstate             <= R_READ;
               elsif obj_hit = '0' and obj_pend = '0' then
                  -- read the whole 16x16 tile: its other 15 rows serve the next lines
                  rclient            <= C_OBJ;
                  obj_req            <= obj_addr_i(22 downto 7);
                  obj_fidx           <= obj_idx;
                  obj_val(obj_idx)   <= '0';             -- the entry is invalid while it is filled
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_GFX_BASE, 32) +
                                                         unsigned(std_logic_vector'(obj_addr_i(22 downto 7) & "000000")));
                  m_avm_burstcount_o <= x"40";
                  obj_pend           <= '1';
                  rstate             <= R_READ;
               else
                  -- scroll layers, scroll1 first: one row burst each
                  for k in 2 downto 0 loop            -- the last match (lowest k) wins
                     if scr_cs(k) = '1' and scr_hit(k) = '0' and scr_pend(k) = '0' then
                        rclient              <= std_logic_vector(unsigned(C_SCR1) + k);
                        scr_req(k)           <= scr_addr(k)(22 downto 4);
                        scr_fidx(k)          <= scr_idx(k);
                        m_avm_read_o         <= '1';
                        m_avm_address_o      <= std_logic_vector(to_unsigned(G_GFX_BASE, 32) +
                                                                 unsigned(std_logic_vector'(scr_addr(k)(22 downto 4) & "000")));
                        m_avm_burstcount_o   <= x"08";
                        rstate               <= R_READ;
                     end if;
                  end loop;
               end if;

            when R_READ =>
               if m_avm_waitrequest_i = '0' then
                  m_avm_read_o <= '0';
                  if rclient = C_MAIN then
                     -- the line is invalid while it is being written
                     val(to_integer(fill_way))(fill_set) <= '0';
                  end if;
                  for k in 0 to 2 loop
                     if rclient = std_logic_vector(unsigned(C_SCR1) + k) then
                        scr_val(k)(scr_fidx(k)) <= '0';   -- invalid while it is filled
                        scr_pend(k)             <= '1';
                     end if;
                  end loop;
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
            val           <= (others => (others => '0'));
            obj_val       <= (others => '0');
            scr_val       <= (others => (others => '0'));
            if rstate = R_READ and m_avm_waitrequest_i = '1' then
               -- the read was not taken: nothing will come back for it
               -- (a scr read only sets scr_pend once it is taken)
               case rclient is
                  when C_MAIN => main_pend <= '0';
                  when C_OBJ  => obj_pend  <= '0';
                  when others => null;
               end case;
            end if;
         end if;
      end if;
   end process p_fsm;

end architecture synthesis;
