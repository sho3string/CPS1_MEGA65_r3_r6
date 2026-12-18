----------------------------------------------------------------------------------
-- SF2 HyperRAM test: CPS1 graphics fetch generator
--
-- Replays jtcps1's per-line graphics ROM traffic (32-bit reads, rom_half selects one
-- half of a 64-bit ROM word, see jtcps1_tilemap.v / jtcps1_obj_draw.v):
--
--    scroll 1   8 x 8  tiles: 49 tiles x 1 read  of 32 bits
--    scroll 2  16 x 16 tiles: 25 tiles x 2 reads of 32 bits (adjacent)
--    scroll 3  32 x 32 tiles: 13 tiles x 4 reads of 32 bits (adjacent)
--    objects   16 x 16 tiles: N  tiles x 2 reads of 32 bits (adjacent)
--
-- In burst mode the adjacent reads of one tile row are merged into one burst
-- (4 or 8 words), which is what a HyperRAM-aware port would do.
--
-- Tile codes are random (LFSR), so addresses are random within the graphics region.
-- The issue side runs ahead of the data: hrt_mux decides how many reads may be in
-- flight (1 = like one jtframe SDRAM slot). Every returned word is checked against
-- the fill pattern.
--
-- done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.hrt_pkg.all;

entity hrt_gfx_gen is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      enable_i       : in  std_logic;                     -- '0' while HyperRAM is being filled
      burst_i        : in  std_logic;                     -- '1' = merge tile rows into bursts
      obj_tiles_i    : in  unsigned(6 downto 0);          -- object tiles per line (0 to 127)

      line_start_i   : in  std_logic;
      fetch_i        : in  std_logic;

      -- Read requests to hrt_mux
      req_valid_o    : out std_logic;
      req_ready_i    : in  std_logic;
      req_addr_o     : out unsigned(C_HR_AW-1 downto 0);
      req_len_o      : out unsigned(4 downto 0);          -- words: 2, 4 or 8
      rd_valid_i     : in  std_logic;
      rd_data_i      : in  std_logic_vector(15 downto 0);

      -- Results
      line_done_o    : out std_logic;                     -- pulse: all reads of a line returned
      line_cycles_o  : out unsigned(15 downto 0);         -- core clocks from line start to last word
      late_o         : out std_logic;                     -- pulse: a line was still busy at the next line start
      err_o          : out std_logic;                     -- pulse: a word did not match the pattern
      err_addr_o     : out unsigned(C_HR_AW-1 downto 0);
      err_data_o     : out std_logic_vector(15 downto 0)
   );
end entity hrt_gfx_gen;

architecture synthesis of hrt_gfx_gen is

   type phase_t is (IDLE_PH, S1_PH, S2_PH, S3_PH, OBJ_PH);

   -- Issue side
   signal phase      : phase_t := IDLE_PH;               -- IDLE_PH: no more reads to issue for this line
   signal busy       : std_logic := '0';                 -- line in progress (issue or receive)
   signal tiles_left : unsigned(6 downto 0);             -- tiles left in this phase, incl. the current one
   signal reads_left : unsigned(2 downto 0);             -- reads left in the current tile, incl. the current one
   signal req_valid  : std_logic := '0';
   signal req_addr   : unsigned(C_HR_AW-1 downto 0);
   signal req_len    : unsigned(4 downto 0);
   signal lfsr       : std_logic_vector(31 downto 0) := x"ACE1_2468";
   signal cycles     : unsigned(15 downto 0);

   -- Receive side: the reads that were issued and are not complete yet (FIFO)
   constant C_QD     : natural := 16;
   type addr_q_t is array (0 to C_QD-1) of unsigned(C_HR_AW-1 downto 0);
   type len_q_t  is array (0 to C_QD-1) of unsigned(4 downto 0);
   signal q_addr     : addr_q_t;
   signal q_len      : len_q_t;
   signal q_wr       : natural range 0 to C_QD-1 := 0;
   signal q_rd       : natural range 0 to C_QD-1 := 0;
   signal q_cnt      : natural range 0 to C_QD := 0;
   signal rx_addr    : unsigned(C_HR_AW-1 downto 0);     -- address of the next expected word
   signal rx_left    : unsigned(4 downto 0) := (others => '0');   -- words left of the read at the head

   function reads_per_tile(row32 : natural; burst : std_logic) return natural is
   begin
      if burst = '1' then
         return 1;
      else
         return row32;
      end if;
   end function reads_per_tile;

   function words_per_read(row32 : natural; burst : std_logic) return natural is
   begin
      if burst = '1' then
         return 2 * row32;
      else
         return 2;
      end if;
   end function words_per_read;

   function row32_of(ph : phase_t) return natural is
   begin
      case ph is
         when S2_PH  => return 2;
         when S3_PH  => return 4;
         when OBJ_PH => return 2;
         when others => return 1;
      end case;
   end function row32_of;

   function lfsr_next(v : std_logic_vector(31 downto 0)) return std_logic_vector is
   begin
      -- x^32 + x^22 + x^2 + x + 1
      return v(30 downto 0) & (v(31) xor v(21) xor v(1) xor v(0));
   end function lfsr_next;

   -- Random tile row address, aligned to 8 words so a burst never crosses an 8-word boundary
   function tile_addr(v : std_logic_vector(31 downto 0)) return unsigned is
   begin
      return to_unsigned(C_GFX_BASE, C_HR_AW) + unsigned("0" & v(20 downto 3) & "000");
   end function tile_addr;

begin

   req_valid_o <= req_valid;
   req_addr_o  <= req_addr;
   req_len_o   <= req_len;

   p_gen : process (clk_i)
      variable next_ph    : phase_t;
      variable next_cnt   : natural range 0 to 127;
      variable start_tile : boolean;
      variable push, pop  : boolean;
      variable left       : unsigned(4 downto 0);
      variable chk_addr   : unsigned(C_HR_AW-1 downto 0);
   begin
      if rising_edge(clk_i) then
         line_done_o <= '0';
         late_o      <= '0';
         err_o       <= '0';
         push        := false;
         pop         := false;

         if cycles /= x"FFFF" then
            cycles <= cycles + 1;
         end if;

         ------------------------------------------------------------------------------
         -- Issue side: on every accepted request, line up the next one
         ------------------------------------------------------------------------------
         if req_valid = '1' and req_ready_i = '1' then
            push       := true;
            req_valid  <= '0';
            start_tile := false;
            next_ph    := phase;
            next_cnt   := 0;
            if reads_left > 1 then
               reads_left <= reads_left - 1;
               req_addr   <= req_addr + req_len;                -- adjacent 32-bit half
               req_valid  <= '1';
            elsif tiles_left > 1 then
               tiles_left <= tiles_left - 1;
               start_tile := true;
            else
               -- Phase finished: find the next phase that has tiles
               next_ph := IDLE_PH;
               case phase is
                  when S1_PH  => next_ph := S2_PH; next_cnt := 25;
                  when S2_PH  => next_ph := S3_PH; next_cnt := 13;
                  when S3_PH  =>
                     if obj_tiles_i /= 0 then
                        next_ph := OBJ_PH; next_cnt := to_integer(obj_tiles_i);
                     end if;
                  when others => null;
               end case;
               phase <= next_ph;
               if next_ph /= IDLE_PH then
                  tiles_left <= to_unsigned(next_cnt, 7);
                  start_tile := true;
               end if;
            end if;

            if start_tile then
               lfsr       <= lfsr_next(lfsr);
               reads_left <= to_unsigned(reads_per_tile(row32_of(next_ph), burst_i), 3);
               req_addr   <= tile_addr(lfsr);
               req_len    <= to_unsigned(words_per_read(row32_of(next_ph), burst_i), 5);
               req_valid  <= '1';
            end if;
         end if;

         ------------------------------------------------------------------------------
         -- Receive side: check every word, track which read it belongs to
         ------------------------------------------------------------------------------
         left     := rx_left;
         chk_addr := rx_addr;
         if left = 0 and q_cnt > 0 then
            -- Next read becomes the head (its first word may arrive in this same clock)
            chk_addr := q_addr(q_rd);
            left     := q_len(q_rd);
            pop      := true;
         end if;

         if rd_valid_i = '1' then
            -- The mux returns words strictly in issue order
            if rd_data_i /= hrt_pattern(chk_addr) then
               err_o      <= '1';
               err_addr_o <= chk_addr;
               err_data_o <= rd_data_i;
            end if;
            chk_addr := chk_addr + 1;
            left     := left - 1;
         end if;
         rx_addr <= chk_addr;
         rx_left <= left;

         if push then
            q_addr(q_wr) <= req_addr;
            q_len(q_wr)  <= req_len;
            q_wr         <= (q_wr + 1) mod C_QD;
         end if;
         if pop then
            q_rd <= (q_rd + 1) mod C_QD;
         end if;
         if push and not pop then
            q_cnt <= q_cnt + 1;
         elsif pop and not push then
            q_cnt <= q_cnt - 1;
         end if;

         -- Line complete: nothing left to issue, nothing queued, nothing at the head
         if busy = '1' and phase = IDLE_PH and req_valid = '0' and q_cnt = 0 and not push and left = 0 then
            busy          <= '0';
            line_done_o   <= '1';
            line_cycles_o <= cycles;
         end if;

         ------------------------------------------------------------------------------
         -- Line start: begin a new line, or count it as late if the previous one is still busy
         ------------------------------------------------------------------------------
         if line_start_i = '1' and fetch_i = '1' and enable_i = '1' then
            if busy = '1' then
               late_o <= '1';
            else
               busy       <= '1';
               phase      <= S1_PH;
               cycles     <= (others => '0');
               tiles_left <= to_unsigned(49, 7);
               reads_left <= to_unsigned(1, 3);
               lfsr       <= lfsr_next(lfsr);
               req_addr   <= tile_addr(lfsr);
               req_len    <= to_unsigned(2, 5);
               req_valid  <= '1';
            end if;
         end if;

         if rst_i = '1' then
            phase     <= IDLE_PH;
            busy      <= '0';
            req_valid <= '0';
            cycles    <= (others => '0');
            q_wr      <= 0;
            q_rd      <= 0;
            q_cnt     <= 0;
            rx_left   <= (others => '0');
         end if;
      end if;
   end process p_gen;

end architecture synthesis;
