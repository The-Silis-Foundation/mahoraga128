-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.9 - Option C Split/Merge TTA-SMT Verification Testbench
-- Verifies:
--   1. Reset in Merged Mode (split_active='0', hart1_parked='1')
--   2. Atomic drain barrier Merged -> Split (waits while lsu0/lsu1 are busy!)
--   3. Split Mode independent Hart 1 (GCU1) execution + HART_ID=1 discovery
--   4. Fair 2-to-1 round-robin arbitration on simultaneous MUL0 & SHIFT0 contention
--      (proving winner alternates 0 -> 1 -> 0 and losing hart stalls 1 cycle)
--   5. Atomic drain barrier Split -> Merged (parks Hart 1 cleanly)
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity tb_smt is
  generic (
    G_STALL_STRESS : boolean := false
  );
end entity tb_smt;

architecture sim of tb_smt is
  signal clk           : std_logic := '0';
  signal rst           : std_logic := '1';
  signal mode_we       : std_logic := '0';
  signal mode_req      : std_logic := '0';
  signal h1_boot_pc    : xlen_t := x"00001000";
  signal lsu0_busy     : std_logic := '0';
  signal lsu1_busy     : std_logic := '0';
  signal h1_stall      : std_logic := '0';
  signal h1_bval       : std_logic := '0';
  signal h1_a_we       : std_logic := '0';
  signal h1_a_data     : xlen_t := (others => '0');
  signal h1_trig_we    : std_logic := '0';
  signal h1_trig_op    : std_logic_vector(2 downto 0) := (others => '0');
  signal h1_trig_b     : xlen_t := (others => '0');
  signal mul_req0      : std_logic := '0';
  signal mul_req1      : std_logic := '0';
  signal shf_req0      : std_logic := '0';
  signal shf_req1      : std_logic := '0';
  signal split_active  : std_logic;
  signal barrier_stall : std_logic;
  signal h1_parked     : std_logic;
  signal h1_pc         : xlen_t;
  signal h1_halted     : std_logic;
  signal h1_flags      : flags_t;
  signal h1_csr        : xlen_t;
  signal mul_gnt0      : std_logic;
  signal mul_gnt1      : std_logic;
  signal mul_stl0      : std_logic;
  signal mul_stl1      : std_logic;
  signal shf_gnt0      : std_logic;
  signal shf_gnt1      : std_logic;
  signal shf_stl0      : std_logic;
  signal shf_stl1      : std_logic;
  signal done          : boolean := false;
begin
  clk <= not clk after 5 ns when not done else '0';

  u_dut : entity work.smt_ctrl
    generic map (
      G_SMT_EN => true
    )
    port map (
      clk_i           => clk,
      rst_i           => rst,
      mode_we_i       => mode_we,
      mode_req_i      => mode_req,
      hart1_boot_pc_i => h1_boot_pc,
      lsu0_busy_i     => lsu0_busy,
      lsu1_busy_i     => lsu1_busy,
      h1_stall_i      => h1_stall,
      h1_bundle_val_i => h1_bval,
      h1_repeat_i     => (others => '0'),
      h1_halt_i       => '0',
      h1_a_we_i       => h1_a_we,
      h1_a_data_i     => h1_a_data,
      h1_trig_we_i    => h1_trig_we,
      h1_trig_op_i    => h1_trig_op,
      h1_trig_b_i     => h1_trig_b,
      h1_alu1_fwe_i   => '0',
      h1_alu1_fz_i    => '0',
      h1_alu1_fc_i    => '0',
      h1_alu1_fany_i  => '0',
      h1_alu1_fall_i  => '0',
      h1_b1_we_i      => '0',
      h1_b1_data_i    => '0',
      mul_req0_i      => mul_req0,
      mul_req1_i      => mul_req1,
      shf_req0_i      => shf_req0,
      shf_req1_i      => shf_req1,
      split_active_o  => split_active,
      barrier_stall_o => barrier_stall,
      hart1_parked_o  => h1_parked,
      hart1_pc_o      => h1_pc,
      hart1_halted_o  => h1_halted,
      hart1_flags_o   => h1_flags,
      hart1_csr_o     => h1_csr,
      mul_gnt0_o      => mul_gnt0,
      mul_gnt1_o      => mul_gnt1,
      mul_stall0_o    => mul_stl0,
      mul_stall1_o    => mul_stl1,
      shf_gnt0_o      => shf_gnt0,
      shf_gnt1_o      => shf_gnt1,
      shf_stall0_o    => shf_stl0,
      shf_stall1_o    => shf_stl1
    );

  process
  begin
    -- 1. Reset check: Merged mode, Hart 1 parked
    wait until rising_edge(clk);
    wait until rising_edge(clk);
    rst <= '0';
    wait for 1 ns;
    assert split_active = '0' and h1_parked = '1'
      report "Must reset in Merged mode with Hart 1 parked" severity failure;

    -- 2. Request Split Mode while LSU0 is busy -> barrier_stall MUST hold until drained!
    lsu0_busy <= '1';
    mode_we   <= '1';
    mode_req  <= '1';
    wait until rising_edge(clk);
    mode_we   <= '0';
    wait for 1 ns;
    assert barrier_stall = '1' and split_active = '0'
      report "Drain barrier must stall transition to Split" severity failure;

    -- Wait 2 extra busy cycles (stall stress or draining LSU)
    wait until rising_edge(clk);
    wait for 1 ns;
    assert barrier_stall = '1' and split_active = '0'
      report "Must remain stalled while LSU0 is busy" severity failure;

    -- Release LSU0 -> transitions cleanly to Split Mode
    lsu0_busy <= '0';
    wait until rising_edge(clk);
    wait for 1 ns;
    assert split_active = '1' and h1_parked = '0' and barrier_stall = '0'
      report "Must enter Split Mode once drained" severity failure;
    assert h1_pc = x"00001000"
      report "Hart 1 PC must start at boot PC 0x1000" severity failure;

    -- 3. Hart 1 reads MARCH_CFG3 (0x4D) -> HART_ID field [19:16] must be 1,
    --    and reads MARCH_CFG2 (0x4C) -> HAS_SMT bit [27] must be 1
    h1_bval    <= '1';
    h1_trig_we <= '1';
    h1_trig_op <= GCU_OP_CSR_RD;
    h1_trig_b  <= std_logic_vector(to_unsigned(CSR_MARCH_CFG3_ADDR, XLEN));
    wait until rising_edge(clk);
    h1_trig_we <= '0';
    wait for 1 ns;
    assert h1_csr(19 downto 16) = x"1"
      report "GCU1 MARCH_CFG3.HART_ID must equal 1" severity failure;

    h1_trig_we <= '1';
    h1_trig_op <= GCU_OP_CSR_RD;
    h1_trig_b  <= std_logic_vector(to_unsigned(CSR_MARCH_CFG2_ADDR, XLEN));
    wait until rising_edge(clk);
    h1_trig_we <= '0';
    wait for 1 ns;
    assert h1_csr(27) = '1'
      report "GCU1 MARCH_CFG2.HAS_SMT must equal 1" severity failure;

    -- 4. Simultaneous MUL0 & SHIFT0 contention -> verify fair 2:1 round-robin alternation
    mul_req0 <= '1';
    mul_req1 <= '1';
    shf_req0 <= '1';
    shf_req1 <= '1';
    wait for 1 ns;
    -- Cycle A: Hart 0 wins MUL0 & SHIFT0, Hart 1 stalls
    assert mul_gnt0 = '1' and mul_gnt1 = '0' and mul_stl0 = '0' and mul_stl1 = '1'
      report "MUL0 RR cycle A failed" severity failure;
    assert shf_gnt0 = '1' and shf_gnt1 = '0' and shf_stl0 = '0' and shf_stl1 = '1'
      report "SHIFT0 RR cycle A failed" severity failure;

    wait until rising_edge(clk);
    wait for 1 ns;
    -- Cycle B: Hart 1 wins MUL0 & SHIFT0, Hart 0 stalls
    assert mul_gnt0 = '0' and mul_gnt1 = '1' and mul_stl0 = '1' and mul_stl1 = '0'
      report "MUL0 RR cycle B failed" severity failure;
    assert shf_gnt0 = '0' and shf_gnt1 = '1' and shf_stl0 = '1' and shf_stl1 = '0'
      report "SHIFT0 RR cycle B failed" severity failure;

    wait until rising_edge(clk);
    wait for 1 ns;
    -- Cycle C: Back to Hart 0
    assert mul_gnt0 = '1' and mul_gnt1 = '0'
      report "MUL0 RR cycle C failed" severity failure;
    mul_req0 <= '0'; mul_req1 <= '0'; shf_req0 <= '0'; shf_req1 <= '0';

    -- 5. Request Merged Mode while LSU1 is busy -> wait for drain, then park Hart 1
    lsu1_busy <= '1';
    mode_we   <= '1';
    mode_req  <= '0';
    wait until rising_edge(clk);
    mode_we   <= '0';
    wait for 1 ns;
    assert barrier_stall = '1' and split_active = '0'
      report "Drain barrier must stall transition to Merged" severity failure;

    if G_STALL_STRESS then
      wait until rising_edge(clk);
      wait until rising_edge(clk);
    end if;
    lsu1_busy <= '0';
    wait until rising_edge(clk);
    wait for 1 ns;
    assert split_active = '0' and h1_parked = '1' and barrier_stall = '0'
      report "Must return cleanly to Merged Mode with Hart 1 parked" severity failure;

    report "[tb_smt] PASS: Option C Split/Merge drain barrier, GCU1 HART_ID=1/HAS_SMT=1, and MUL0/SHIFT0 2:1 RR arbiter verified (stall=" &
           boolean'image(G_STALL_STRESS) & ")";
    done <= true;
    wait;
  end process;
end architecture sim;
