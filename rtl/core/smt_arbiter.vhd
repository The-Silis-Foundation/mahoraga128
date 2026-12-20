-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.9 - 2-to-1 Round-Robin Shared FU Arbiter (Option C TTA-SMT)
-- Used in Split Mode (G_SMT_EN = true) to arbitrate shared MUL0 / SHIFT0.
-- Guarantees fair forward progress and zero cross-hart data corruption.
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;

entity smt_arbiter is
  port (
    clk_i    : in  std_logic;
    rst_i    : in  std_logic;
    split_i  : in  std_logic;
    req0_i   : in  std_logic;
    req1_i   : in  std_logic;
    grant0_o : out std_logic;
    grant1_o : out std_logic;
    stall0_o : out std_logic;
    stall1_o : out std_logic;
    winner_o : out std_logic -- '0' = Hart 0, '1' = Hart 1
  );
end entity smt_arbiter;

architecture rtl of smt_arbiter is
  signal rr_pref_reg : std_logic := '0';
  signal g0_c, g1_c  : std_logic;
  signal s0_c, s1_c  : std_logic;
begin

  p_comb : process (split_i, req0_i, req1_i, rr_pref_reg)
  begin
    g0_c <= '0';
    g1_c <= '0';
    s0_c <= '0';
    s1_c <= '0';

    if split_i = '0' then
      -- Merged mode: Hart 0 has exclusive ownership
      g0_c <= req0_i;
    elsif req0_i = '1' and req1_i = '1' then
      -- Simultaneous contention: fair round-robin grant, stall loser 1 cycle
      if rr_pref_reg = '0' then
        g0_c <= '1';
        s1_c <= '1';
      else
        g1_c <= '1';
        s0_c <= '1';
      end if;
    elsif req0_i = '1' then
      g0_c <= '1';
    elsif req1_i = '1' then
      g1_c <= '1';
    end if;
  end process p_comb;

  grant0_o <= g0_c;
  grant1_o <= g1_c;
  stall0_o <= s0_c;
  stall1_o <= s1_c;
  winner_o <= '1' when g1_c = '1' else '0';

  p_seq : process (clk_i)
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        rr_pref_reg <= '0';
      elsif split_i = '1' and req0_i = '1' and req1_i = '1' then
        rr_pref_reg <= not rr_pref_reg;
      end if;
    end if;
  end process p_seq;

end architecture rtl;
