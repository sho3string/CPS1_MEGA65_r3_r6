----------------------------------------------------------------------------------
-- Street Fighter II for MEGA65: first, simple HyperRAM path for jtcps1
--
-- Serves the 68000 program bus (main) and the two graphics buses (obj, scr)
-- from HyperRAM, and writes the words that the ROM loader delivers.
--
-- V0.5: the 68000 reads through a 4 kB 2-way set-associative cache with
-- 16-byte lines (8-word burst refills), sized from the MAME trace (about 1.4
-- misses per line). Graphics are still read one 32-bit word at a time with one
-- read in flight, so expect missing sprites/tiles until the graphics row
-- adapters and several reads in flight are added.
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
--    gfx:  G_GFX_BASE  + byte address / 2, two words per 32-bit read;
--          bits 15:0 come from the lower address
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

      error_o               : out std_logic                      -- a read timed out (sticky, debug)
   );
end entity sf2_hr_bridge;

architecture synthesis of sf2_hr_bridge is

   type state_t is (S_IDLE, S_WRITE, S_READ, S_DATA, S_FILL);
   signal state      : state_t := S_IDLE;

   constant C_MAIN   : natural := 0;
   constant C_OBJ    : natural := 1;
   constant C_SCR    : natural := 2;

   signal client     : natural range 0 to 2 := 0;
   signal beat       : std_logic := '0';
   signal timeout    : unsigned(15 downto 0) := (others => '0');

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
   signal fill_cnt   : unsigned(2 downto 0) := (others => '0');
   signal flush      : std_logic;
   signal obj_tag    : std_logic_vector(22 downto 2) := (others => '0');
   signal obj_val    : std_logic := '0';
   signal obj_q      : std_logic_vector(31 downto 0) := (others => '0');
   signal scr_tag    : std_logic_vector(22 downto 2) := (others => '0');
   signal scr_val    : std_logic := '0';
   signal scr_q      : std_logic_vector(31 downto 0) := (others => '0');
   signal req_tag    : std_logic_vector(22 downto 1) := (others => '0');
   signal low_word   : std_logic_vector(15 downto 0) := (others => '0');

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

   rd_addr <= m_hit1 & main_addr_i(10 downto 1);
   wr_addr <= fill_way & std_logic_vector(to_unsigned(fill_set, 7)) & std_logic_vector(fill_cnt);
   wr_en   <= '1' when state = S_FILL and m_avm_readdatavalid_i = '1' else '0';
   flush   <= '1' when state = S_IDLE and ld_valid_i = '1' else '0';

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
   obj_hit  <= obj_val  when obj_tag  = obj_addr_i  else '0';
   scr_hit  <= scr_val  when scr_tag  = scr_addr_i  else '0';

   main_ok_o   <= main_cs_i and main_hq when main_aq = main_addr_i else '0';
   obj_ok_o    <= obj_hit;
   scr_ok_o    <= scr_cs_i and scr_hit;
   main_data_o <= rd_q;
   obj_data_o  <= obj_q;
   scr_data_o  <= scr_q;

   m_avm_byteenable_o <= "11";

   p_fsm : process (clk_i)
   begin
      if rising_edge(clk_i) then
         ld_ready_o <= '0';

         if main_cs_i = '1' and m_hit = '1' then
            lru(m_set) <= m_hit0;                  -- replace the other way next time
         end if;

         case state is
            when S_IDLE =>
               m_avm_write_o <= '0';
               m_avm_read_o  <= '0';
               beat          <= '0';
               timeout       <= (others => '0');

               if ld_valid_i = '1' then
                  val0               <= (others => '0');    -- ROM contents change: flush the cache
                  val1               <= (others => '0');
                  m_avm_write_o      <= '1';
                  m_avm_address_o    <= x"00" & "00" & ld_addr_i;
                  m_avm_writedata_o  <= ld_data_i;
                  m_avm_burstcount_o <= x"01";
                  ld_ready_o         <= '1';                -- taken: the loader drops ld_valid
                  state              <= S_WRITE;
               elsif main_cs_i = '1' and m_hit = '0' then
                  -- refill the line into the least recently used way (an invalid way first)
                  client             <= C_MAIN;
                  if val0(m_set) = '0' then
                     fill_way <= '0';
                  elsif val1(m_set) = '0' then
                     fill_way <= '1';
                  else
                     fill_way <= lru(m_set);
                  end if;
                  fill_set           <= m_set;
                  fill_tag           <= m_tag;
                  fill_cnt           <= (others => '0');
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_MAIN_BASE, 32) +
                                                         unsigned(std_logic_vector'(main_addr_i(19 downto 4) & "000")));
                  m_avm_burstcount_o <= x"08";
                  state              <= S_READ;
               elsif obj_hit = '0' then
                  client             <= C_OBJ;
                  req_tag            <= obj_addr_i & '0';
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_GFX_BASE, 32) +
                                                         unsigned(obj_addr_i & '0'));
                  m_avm_burstcount_o <= x"02";
                  state              <= S_READ;
               elsif scr_cs_i = '1' and scr_hit = '0' then
                  client             <= C_SCR;
                  req_tag            <= scr_addr_i & '0';
                  m_avm_read_o       <= '1';
                  m_avm_address_o    <= std_logic_vector(to_unsigned(G_GFX_BASE, 32) +
                                                         unsigned(scr_addr_i & '0'));
                  m_avm_burstcount_o <= x"02";
                  state              <= S_READ;
               end if;

            when S_WRITE =>
               if m_avm_waitrequest_i = '0' then
                  m_avm_write_o <= '0';
                  state         <= S_IDLE;
               end if;

            when S_READ =>
               if m_avm_waitrequest_i = '0' then
                  m_avm_read_o <= '0';
                  if client = C_MAIN then
                     -- the line is invalid while it is being written
                     if fill_way = '0' then
                        val0(fill_set) <= '0';
                     else
                        val1(fill_set) <= '0';
                     end if;
                     state <= S_FILL;
                  else
                     state <= S_DATA;
                  end if;
               end if;

            when S_FILL =>
               timeout <= timeout + 1;
               if m_avm_readdatavalid_i = '1' then
                  timeout  <= (others => '0');
                  fill_cnt <= fill_cnt + 1;
                  if fill_cnt = "111" then
                     if fill_way = '0' then
                        tag0(fill_set) <= fill_tag;
                        val0(fill_set) <= '1';
                     else
                        tag1(fill_set) <= fill_tag;
                        val1(fill_set) <= '1';
                     end if;
                     lru(fill_set) <= not fill_way;
                     state         <= S_IDLE;
                  end if;
               elsif timeout = x"FFFF" then
                  error_o <= '1';
                  state   <= S_IDLE;
               end if;

            when S_DATA =>
               timeout <= timeout + 1;
               if m_avm_readdatavalid_i = '1' then
                  beat <= '1';
                  case client is
                     when C_MAIN =>
                        state    <= S_IDLE;                -- not used: the 68000 reads through S_FILL
                     when C_OBJ =>
                        if beat = '0' then
                           low_word <= m_avm_readdata_i;
                        else
                           obj_q   <= m_avm_readdata_i & low_word;
                           obj_tag <= req_tag(22 downto 2);
                           obj_val <= '1';
                           state   <= S_IDLE;
                        end if;
                     when C_SCR =>
                        if beat = '0' then
                           low_word <= m_avm_readdata_i;
                        else
                           scr_q   <= m_avm_readdata_i & low_word;
                           scr_tag <= req_tag(22 downto 2);
                           scr_val <= '1';
                           state   <= S_IDLE;
                        end if;
                  end case;
               elsif timeout = x"FFFF" then
                  error_o <= '1';
                  state   <= S_IDLE;
               end if;
         end case;

         if rst_i = '1' then
            state         <= S_IDLE;
            m_avm_write_o <= '0';
            m_avm_read_o  <= '0';
            val0          <= (others => '0');
            val1          <= (others => '0');
            obj_val       <= '0';
            scr_val       <= '0';
            error_o       <= '0';
         end if;
      end if;
   end process p_fsm;

end architecture synthesis;
