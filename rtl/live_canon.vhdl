-- live_canon.vhdl — VHDL-2008 port of the Live Canon
--
-- Reads papers as a cell fabric, with 5 operations:
--   1. NAVIGATE  - BFS through citations
--   2. CONFLUENCE - join 2+ papers, suggest synthesis
--   3. LINEAGE   - trace F-number through time
--   4. GHOST     - find paper that should exist by shape proximity
--   5. TICK      - re-balance the canon
--
-- This is a synthesizable VHDL-2008 port. The cell-fabric idea is
-- polyformal: the same Live Canon runs in C, Rust, Python, Verilog, VHDL.
--
-- Phase 251 of the polyformalism canon.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity live_canon is
   generic (
      MAX_PAPERS : integer := 256;
      MAX_REFS   : integer := 16
   );
   port (
      clk      : in  std_logic;
      rst_n    : in  std_logic;
      cmd      : in  std_logic_vector(7 downto 0);     -- operation code
      paper_id : in  std_logic_vector(7 downto 0);     -- paper number
      f_number : in  std_logic_vector(7 downto 0);     -- F-number for LINEAGE
      result_0 : out std_logic_vector(15 downto 0);
      result_1 : out std_logic_vector(15 downto 0);
      result_2 : out std_logic_vector(15 downto 0);
      ready    : out std_logic
   );
end live_canon;

architecture rtl of live_canon is
   -- Operation codes
   constant CMD_NOP      : std_logic_vector(7 downto 0) := x"00";
   constant CMD_LINEAGE  : std_logic_vector(7 downto 0) := x"03";
   constant CMD_NAVIGATE : std_logic_vector(7 downto 0) := x"02";
   constant CMD_GHOST    : std_logic_vector(7 downto 0) := x"04";
   constant CMD_TICK     : std_logic_vector(7 downto 0) := x"05";
   constant CMD_HASH     : std_logic_vector(7 downto 0) := x"06";

   -- FNV-1a 64-bit constants
   constant FNV_OFFSET : std_logic_vector(63 downto 0) := x"CBF29CE484222325";
   constant FNV_PRIME  : std_logic_vector(63 downto 0) := x"00000100000001B3";

   -- State
   type state_t is (S_IDLE, S_OP, S_DONE);
   signal state : state_t := S_IDLE;

   -- Cell storage
   type dials_t is array (0 to 15) of std_logic_vector(15 downto 0);
   type paper_t is array (0 to MAX_PAPERS-1) of dials_t;
   signal dials : paper_t := (others => (others => (others => '0')));

   type refs_t is array (0 to MAX_REFS-1) of std_logic_vector(7 downto 0);
   type refs_array_t is array (0 to MAX_PAPERS-1) of refs_t;
   signal refs : refs_array_t := (others => (others => (others => (others => '0'))));

   signal n_papers     : std_logic_vector(15 downto 0) := (others => '0');
   signal state_hash_r : std_logic_vector(63 downto 0) := FNV_OFFSET;

   -- BFS / lineage / ghost working storage
   type queue_t is array (0 to MAX_PAPERS-1) of std_logic_vector(7 downto 0);
   signal visited     : std_logic_vector(0 to MAX_PAPERS-1) := (others => '0');
   signal bfs_queue   : queue_t := (others => (others => '0'));
   signal bfs_head    : std_logic_vector(15 downto 0) := (others => '0');
   signal bfs_tail    : std_logic_vector(15 downto 0) := (others => '0');
   signal n_lineage   : std_logic_vector(15 downto 0) := (others => '0');
   signal n_ghost     : std_logic_vector(15 downto 0) := (others => '0');
   signal tmp_score   : std_logic_vector(15 downto 0) := (others => '0');
   signal best_score  : std_logic_vector(15 downto 0) := (others => '1');
   signal best_idx    : std_logic_vector(7 downto 0) := (others => '0');

begin

   -- FNV-1a 64-bit (combinational)
   function fnv1a_64(h_init : std_logic_vector(63 downto 0);
                      byte_in : std_logic_vector(7 downto 0))
                    return std_logic_vector is
      variable h_var : std_logic_vector(63 downto 0) := h_init;
   begin
      h_var(7 downto 0) := h_init(7 downto 0) xor byte_in;
      return std_logic_vector(unsigned(h_var) * unsigned(FNV_PRIME));
   end function;

   -- Q1.15 quantize
   function q1515(v : std_logic_vector(31 downto 0);
                   max_v : std_logic_vector(31 downto 0))
                 return std_logic_vector is
   begin
      if (v > max_v) then
         return std_logic_vector((resize(unsigned(max_v), 32) * to_unsigned(32767, 32)) /
                                 resize(unsigned(max_v), 32))(15 downto 0);
      else
         return std_logic_vector((resize(unsigned(v), 32) * to_unsigned(32767, 32)) /
                                 resize(unsigned(max_v), 32))(15 downto 0);
      end if;
   end function;

   -- Main state machine
   process(clk, rst_n) is
   begin
      if rst_n = '0' then
         state        <= S_IDLE;
         n_papers     <= (others => '0');
         state_hash_r <= FNV_OFFSET;
         result_0     <= (others => '0');
         result_1     <= (others => '0');
         result_2     <= (others => '0');
         ready        <= '0';
         visited      <= (others => '0');
         bfs_head     <= (others => '0');
         bfs_tail     <= (others => '0');
      elsif rising_edge(clk) then
         case state is
            when S_IDLE =>
               ready <= '0';
               if cmd /= CMD_NOP then
                  state <= S_OP;
               end if;

            when S_OP =>
               case cmd is
                  when CMD_TICK =>
                     result_0 <= n_papers;
                     state   <= S_DONE;

                  when CMD_LINEAGE =>
                     n_lineage <= (others => '0');
                     for i in 0 to MAX_PAPERS-1 loop
                        -- f-number encoded in dials[2] (Q1.15)
                        if dials(i)(2) = q1515("00000000" & f_number, x"00007FFF") then
                           n_lineage <= std_logic_vector(unsigned(n_lineage) + 1);
                        end if;
                     end loop;
                     result_0 <= n_lineage;
                     result_1 <= dials(0)(0);
                     result_2 <= dials(1)(0);
                     state    <= S_DONE;

                  when CMD_NAVIGATE =>
                     bfs_head <= (others => '0');
                     bfs_tail <= (others => '0');
                     visited  <= (others => '0');
                     bfs_queue(to_integer(bfs_tail)) <= paper_id;
                     bfs_tail <= std_logic_vector(unsigned(bfs_tail) + 1);
                     visited(to_integer(unsigned(paper_id))) <= '1';
                     -- BFS expansion (one tick per state)
                     for i in 0 to MAX_PAPERS-1 loop
                        if bfs_head /= bfs_tail and unsigned(bfs_head) < MAX_PAPERS then
                           for j in 0 to MAX_PAPERS-1 loop
                              if unsigned(dials(j)(0)(7 downto 0)) = unsigned(bfs_queue(to_integer(bfs_head))) then
                                 for k in 0 to MAX_REFS-1 loop
                                    if refs(j)(k) /= (others => '0') and
                                       visited(to_integer(unsigned(refs(j)(k)))) = '0' then
                                       visited(to_integer(unsigned(refs(j)(k)))) <= '1';
                                       bfs_queue(to_integer(bfs_tail)) <= refs(j)(k);
                                       bfs_tail <= std_logic_vector(unsigned(bfs_tail) + 1);
                                    end if;
                                 end loop;
                              end if;
                           end loop;
                           bfs_head <= std_logic_vector(unsigned(bfs_head) + 1);
                        end if;
                     end loop;
                     result_0 <= bfs_tail;
                     result_1 <= bfs_queue(0);
                     result_2 <= bfs_queue(1);
                     state    <= S_DONE;

                  when CMD_GHOST =>
                     n_ghost <= (others => '0');
                     best_score <= (others => '1');
                     for i in 0 to MAX_PAPERS-1 loop
                        if dials(i)(0)(7 downto 0) = paper_id then
                           for j in 0 to MAX_PAPERS-1 loop
                              if j /= i then
                                 tmp_score <= abs_q15(dials(i)(0), dials(j)(0));
                                 if tmp_score < best_score then
                                    best_score <= tmp_score;
                                    best_idx   <= dials(j)(0)(7 downto 0);
                                 end if;
                              end if;
                           end loop;
                        end if;
                     end loop;
                     n_ghost   <= std_logic_vector(unsigned(n_ghost) + 1);
                     result_0  <= n_ghost;
                     result_1  <= (others => '0');
                     result_1(7 downto 0) <= best_idx;
                     result_2  <= best_score;
                     state     <= S_DONE;

                  when CMD_HASH =>
                     result_0 <= state_hash_r(15 downto 0);
                     result_1 <= state_hash_r(31 downto 16);
                     result_2 <= state_hash_r(47 downto 32);
                     state    <= S_DONE;

                  when others =>
                     state <= S_IDLE;
               end case;

            when S_DONE =>
               ready <= '1';
               state <= S_IDLE;
         end case;
      end if;
   end process;

   -- abs(a - b) for Q1.15 vectors
   function abs_q15(a, b : std_logic_vector(15 downto 0))
                    return std_logic_vector is
      variable diff : integer;
   begin
      diff := to_integer(signed(a)) - to_integer(signed(b));
      if diff < 0 then diff := -diff; end if;
      if diff > 32767 then diff := 32767; end if;
      return std_logic_vector(to_unsigned(diff, 16));
   end function;

end rtl;
