----------------------------------------------------------------------------------
-- Street Fighter II for MEGA65: SNES pad on a "Trap Them" adapter (R4, R5, R6)
--
-- The adapter connects a SNES pad to a joystick port (as in Joyride's
-- display-trapthem.s and the tb_joyports model of C64MEGA65, issue #98):
--    pin 6 (fire)  latch  (we drive it)
--    pin 4 (right) clock  (we drive it)
--    pin 3 (left)  data   (we read it, low = button pressed)
-- R4 to R6 have an open-drain driver per line ('0' pulls the line low, '1'
-- releases it to the 4.7k pull-up). R3 has no drivers: nothing to read there.
--
-- The pad is two CD4021 shift registers: while the latch is high they take the
-- buttons, then every rising edge of the clock shifts by one. Bit order:
-- B, Y, Select, Start, Up, Down, Left, Right, A, X, L, R, then four 1s, then
-- 0s shift in. Bit 16 is the 17th bit: low means a pad is there (an empty port
-- or a joystick reads high).
--
-- The core sees the port lines only through the M2M debouncer, which takes a
-- line only after it has been stable for 1 ms. So each bit is held for
-- G_BIT_US (default 1100 us): one read of 17 bits takes about 20 ms. With a
-- framework that passes the lines unfiltered, G_BIT_US can be 20 or less.
--
-- buttons_n_o (low active, held between reads):
--    11 R, 10 L, 9 X, 8 A, 7 Right, 6 Left, 5 Down, 4 Up, 3 Start, 2 Select, 1 Y, 0 B
-- All released while disabled or while no pad answers.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sf2_snes_pad is
   generic (
      G_CLK_HZ  : natural := 96_000_000;
      G_BIT_US  : natural := 1100;          -- hold time per bit (debouncer of the framework)
      G_EDGE_US : natural := 12             -- latch pulse and clock low time
   );
   port (
      clk_i       : in  std_logic;
      rst_i       : in  std_logic;
      enable_i    : in  std_logic;
      data_n_i    : in  std_logic;          -- left line of the port (debounced)
      latch_n_o   : out std_logic := '1';   -- '0' pulls the fire line low
      clock_n_o   : out std_logic := '1';   -- '0' pulls the right line low
      buttons_n_o : out std_logic_vector(11 downto 0) := (others => '1');
      present_o   : out std_logic := '0'
   );
end entity sf2_snes_pad;

architecture synthesis of sf2_snes_pad is

   constant C_BIT  : natural := G_CLK_HZ / 1_000_000 * G_BIT_US;
   constant C_EDGE : natural := G_CLK_HZ / 1_000_000 * G_EDGE_US;

   type state_t is (S_IDLE, S_LATCH, S_WAIT, S_CLK_LOW);
   signal state   : state_t := S_IDLE;
   signal cnt     : natural range 0 to C_BIT := 0;
   signal bitn    : natural range 0 to 16 := 0;
   signal sr      : std_logic_vector(11 downto 0) := (others => '1');
   signal data_s  : std_logic_vector(1 downto 0) := "11";

begin

   p_pad : process (clk_i)
   begin
      if rising_edge(clk_i) then
         data_s <= data_s(0) & data_n_i;

         case state is
            when S_IDLE =>                         -- latch low, clock high (released)
               latch_n_o <= '0';
               clock_n_o <= '1';
               if cnt /= 0 then
                  cnt <= cnt - 1;
               elsif enable_i = '1' then
                  latch_n_o <= '1';                 -- latch high: the pad takes its buttons
                  cnt       <= C_EDGE;
                  state     <= S_LATCH;
               end if;

            when S_LATCH =>
               if cnt /= 0 then
                  cnt <= cnt - 1;
               else
                  latch_n_o <= '0';                 -- latch low: bit 0 (B) is on the data line
                  bitn      <= 0;
                  cnt       <= C_BIT;
                  state     <= S_WAIT;
               end if;

            when S_WAIT =>                          -- let the bit pass the debouncer
               if cnt /= 0 then
                  cnt <= cnt - 1;
               elsif bitn = 16 then                 -- 17th bit: low = a pad is there
                  if data_s(1) = '0' then
                     buttons_n_o <= sr;
                     present_o   <= '1';
                  else
                     buttons_n_o <= (others => '1');
                     present_o   <= '0';
                  end if;
                  cnt   <= C_EDGE;
                  state <= S_IDLE;
               else
                  if bitn < 12 then
                     sr(bitn) <= data_s(1);
                  end if;
                  clock_n_o <= '0';                 -- clock low ...
                  cnt       <= C_EDGE;
                  state     <= S_CLK_LOW;
               end if;

            when S_CLK_LOW =>
               if cnt /= 0 then
                  cnt <= cnt - 1;
               else
                  clock_n_o <= '1';                 -- ... and high: the pad shifts
                  bitn      <= bitn + 1;
                  cnt       <= C_BIT;
                  state     <= S_WAIT;
               end if;
         end case;

         if rst_i = '1' or enable_i = '0' then
            state       <= S_IDLE;
            cnt         <= 0;
            latch_n_o   <= '1';                     -- release both lines while disabled
            clock_n_o   <= '1';
            buttons_n_o <= (others => '1');
            present_o   <= '0';
         end if;
      end if;
   end process p_pad;

end architecture synthesis;
