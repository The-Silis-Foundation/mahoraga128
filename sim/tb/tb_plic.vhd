-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.8 - PLIC Priority, Threshold & Claim/Complete Verification TB
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_plic is
end entity tb_plic;

architecture sim of tb_plic is
  signal clk     : std_logic := '0';
  signal rst     : std_logic := '1';
  signal src_irq : std_logic_vector(3 downto 0) := (others => '0');
  signal req_en  : std_logic := '0';
  signal req_we  : std_logic := '0';
  signal addr    : std_logic_vector(23 downto 0) := (others => '0');
  signal wdata   : std_logic_vector(31 downto 0) := (others => '0');
  signal rdata   : std_logic_vector(31 downto 0);
  signal irq_ext : std_logic;
  signal done    : boolean := false;

  procedure bus_wr(
    signal s_en : out std_logic;
    signal s_we : out std_logic;
    signal s_a  : out std_logic_vector(23 downto 0);
    signal s_d  : out std_logic_vector(31 downto 0);
    a_val       : natural;
    d_val       : natural;
    signal s_clk : in std_logic
  ) is
  begin
    s_en <= '1';
    s_we <= '1';
    s_a  <= std_logic_vector(to_unsigned(a_val, 24));
    s_d  <= std_logic_vector(to_unsigned(d_val, 32));
    wait until rising_edge(s_clk);
    s_en <= '0';
    s_we <= '0';
  end procedure;

  procedure bus_rd(
    signal s_en  : out std_logic;
    signal s_we  : out std_logic;
    signal s_a   : out std_logic_vector(23 downto 0);
    a_val        : natural;
    signal s_clk : in std_logic
  ) is
  begin
    s_en <= '1';
    s_we <= '0';
    s_a  <= std_logic_vector(to_unsigned(a_val, 24));
    wait until rising_edge(s_clk);
    s_en <= '0';
    wait for 1 ns;
  end procedure;
begin
  clk <= not clk after 5 ns when not done else '0';

  u_dut : entity work.plic
    generic map (
      G_NUM_SOURCES => 4
    )
    port map (
      clk_i     => clk,
      rst_i     => rst,
      src_irq_i => src_irq,
      req_en_i  => req_en,
      req_we_i  => req_we,
      addr_i    => addr,
      wdata_i   => wdata,
      rdata_o   => rdata,
      irq_ext_o => irq_ext
    );

  process
  begin
    wait until rising_edge(clk);
    wait until rising_edge(clk);
    rst <= '0';
    wait until rising_edge(clk);

    -- Configure src1 prio=2, src2 prio=5, enable src1+src2, threshold=1
    bus_wr(req_en, req_we, addr, wdata, 16#000004#, 2, clk);
    bus_wr(req_en, req_we, addr, wdata, 16#000008#, 5, clk);
    bus_wr(req_en, req_we, addr, wdata, 16#002000#, 16#06#, clk);
    bus_wr(req_en, req_we, addr, wdata, 16#200000#, 1, clk);
    wait for 1 ns;
    assert irq_ext = '0' report "PLIC should be idle before IRQ" severity failure;

    -- Assert src1 & src2 simultaneously -> higher priority src2 must win
    src_irq <= "0011";
    wait until rising_edge(clk);
    wait for 1 ns;
    src_irq <= "0000";
    assert irq_ext = '1' report "PLIC irq_ext should assert" severity failure;

    -- Claim -> must return 2
    bus_rd(req_en, req_we, addr, 16#200004#, clk);
    assert to_integer(unsigned(rdata)) = 2
      report "PLIC claim expected src 2, got " & integer'image(to_integer(unsigned(rdata)))
      severity failure;

    -- Next claim -> must return 1
    bus_rd(req_en, req_we, addr, 16#200004#, clk);
    assert to_integer(unsigned(rdata)) = 1
      report "PLIC claim expected src 1, got " & integer'image(to_integer(unsigned(rdata)))
      severity failure;

    wait for 1 ns;
    assert irq_ext = '0' report "PLIC irq_ext should deassert after claiming both" severity failure;

    -- Complete both sources
    bus_wr(req_en, req_we, addr, wdata, 16#200004#, 2, clk);
    bus_wr(req_en, req_we, addr, wdata, 16#200004#, 1, clk);

    -- Threshold masking: set threshold=3, fire src1 (prio=2) -> must NOT assert irq_ext
    bus_wr(req_en, req_we, addr, wdata, 16#200000#, 3, clk);
    src_irq <= "0001";
    wait until rising_edge(clk);
    wait for 1 ns;
    src_irq <= "0000";
    assert irq_ext = '0' report "PLIC threshold=3 should mask prio=2 src1" severity failure;

    report "[tb_plic] PASS: priority arbitration, claim/complete, and threshold masking verified";
    done <= true;
    wait;
  end process;
end architecture sim;
