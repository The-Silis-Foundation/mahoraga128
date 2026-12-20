-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.9 - Option C Split/Merge TTA-SMT Controller (Drain Barrier + GCU1)
-- Active only when G_SMT_EN = true (0 extra LUTs / FFs when disabled).
--
-- Modes (CSR_SMT_MODE @ 0x4E):
--   0 = Merged Mode (1x8-bus 128-bit single hart; Hart 1 parked)
--   1 = Split Mode  (2x4-bus 64-bit dual-hart SMP; BUS0..3/ALU0/LSU0 = Hart 0,
--                    BUS4..7/ALU1/LSU1 = Hart 1, MUL0/SHIFT0 = 2:1 RR arbiter)
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity smt_ctrl is
  generic (
    G_SMT_EN         : boolean := false;
    G_DIV_EN         : boolean := FU_DIV_EN;
    G_RF_INDIRECT_EN : boolean := RF_INDIRECT_EN;
    G_SWAR_NIBBLE_EN : boolean := SWAR_NIBBLE_EN;
    G_ALU_LATENCY    : integer range 1 to 2 := 2
  );
  port (
    clk_i           : in  std_logic;
    rst_i           : in  std_logic;
    -- Mode switch request from Hart 0 CSR_SMT_MODE write
    mode_we_i       : in  std_logic;
    mode_req_i      : in  std_logic;
    hart1_boot_pc_i : in  xlen_t;
    -- In-flight transaction status for atomic drain barrier
    lsu0_busy_i     : in  std_logic;
    lsu1_busy_i     : in  std_logic;
    -- Hart 1 execution / GCU1 control inputs (active in Split Mode)
    h1_stall_i      : in  std_logic;
    h1_bundle_val_i : in  std_logic;
    h1_repeat_i     : in  std_logic_vector(3 downto 0);
    h1_halt_i       : in  std_logic;
    h1_a_we_i       : in  std_logic;
    h1_a_data_i     : in  xlen_t;
    h1_trig_we_i    : in  std_logic;
    h1_trig_op_i    : in  std_logic_vector(2 downto 0);
    h1_trig_b_i     : in  xlen_t;
    h1_alu1_fwe_i   : in  std_logic;
    h1_alu1_fz_i    : in  std_logic;
    h1_alu1_fc_i    : in  std_logic;
    h1_alu1_fany_i  : in  std_logic;
    h1_alu1_fall_i  : in  std_logic;
    h1_b1_we_i      : in  std_logic;
    h1_b1_data_i    : in  std_logic;
    -- Shared FU contention requests
    mul_req0_i      : in  std_logic;
    mul_req1_i      : in  std_logic;
    shf_req0_i      : in  std_logic;
    shf_req1_i      : in  std_logic;
    -- Mode & barrier outputs
    split_active_o  : out std_logic;
    barrier_stall_o : out std_logic;
    hart1_parked_o  : out std_logic;
    hart1_pc_o      : out xlen_t;
    hart1_halted_o  : out std_logic;
    hart1_flags_o   : out flags_t;
    hart1_csr_o     : out xlen_t;
    -- Shared FU arbiter outputs
    mul_gnt0_o      : out std_logic;
    mul_gnt1_o      : out std_logic;
    mul_stall0_o    : out std_logic;
    mul_stall1_o    : out std_logic;
    shf_gnt0_o      : out std_logic;
    shf_gnt1_o      : out std_logic;
    shf_stall0_o    : out std_logic;
    shf_stall1_o    : out std_logic
  );
end entity smt_ctrl;

architecture rtl of smt_ctrl is
begin

  gen_off : if not G_SMT_EN generate
    split_active_o  <= '0';
    barrier_stall_o <= '0';
    hart1_parked_o  <= '1';
    hart1_pc_o      <= (others => '0');
    hart1_halted_o  <= '1';
    hart1_flags_o   <= FLAGS_ZERO;
    hart1_csr_o     <= (others => '0');
    mul_gnt0_o      <= mul_req0_i;
    mul_gnt1_o      <= '0';
    mul_stall0_o    <= '0';
    mul_stall1_o    <= '0';
    shf_gnt0_o      <= shf_req0_i;
    shf_gnt1_o      <= '0';
    shf_stall0_o    <= '0';
    shf_stall1_o    <= '0';
  end generate gen_off;

  gen_on : if G_SMT_EN generate
    type smt_state_t is (SMT_MERGED, SMT_DRAIN_TO_SPLIT, SMT_SPLIT, SMT_DRAIN_TO_MERGED);
    signal state_reg    : smt_state_t := SMT_MERGED;
    signal split_act_s  : std_logic;
    signal barrier_s    : std_logic;
    signal gcu1_rst     : std_logic;
    signal gcu1_fwe     : std_logic_vector(0 to N_ALU_SWAR-1);
    signal gcu1_fz      : std_logic_vector(0 to N_ALU_SWAR-1);
    signal gcu1_fc      : std_logic_vector(0 to N_ALU_SWAR-1);
    signal gcu1_fany    : std_logic_vector(0 to N_ALU_SWAR-1);
    signal gcu1_fall    : std_logic_vector(0 to N_ALU_SWAR-1);
    signal gcu1_pc_f    : xlen_t;
    signal gcu1_pc_e    : xlen_t;
    signal gcu1_halted  : std_logic;
    signal gcu1_csr     : xlen_t;
    signal gcu1_flags   : flags_t;
  begin
    split_act_s <= '1' when state_reg = SMT_SPLIT else '0';
    barrier_s   <= '1' when (state_reg = SMT_DRAIN_TO_SPLIT or state_reg = SMT_DRAIN_TO_MERGED) else '0';
    gcu1_rst    <= '1' when (rst_i = '1' or state_reg = SMT_MERGED) else '0';

    split_active_o  <= split_act_s;
    barrier_stall_o <= barrier_s;
    hart1_parked_o  <= not split_act_s;
    hart1_pc_o      <= std_logic_vector(unsigned(hart1_boot_pc_i) + unsigned(gcu1_pc_f));
    hart1_halted_o  <= gcu1_halted;
    hart1_flags_o   <= gcu1_flags;
    hart1_csr_o     <= gcu1_csr;

    -- Drain-barrier mode-switch FSM
    p_fsm : process (clk_i)
    begin
      if rising_edge(clk_i) then
        if rst_i = '1' then
          state_reg <= SMT_MERGED;
        else
          case state_reg is
            when SMT_MERGED =>
              if mode_we_i = '1' and mode_req_i = '1' then
                state_reg <= SMT_DRAIN_TO_SPLIT;
              end if;

            when SMT_DRAIN_TO_SPLIT =>
              if lsu0_busy_i = '0' and lsu1_busy_i = '0' then
                state_reg <= SMT_SPLIT;
              end if;

            when SMT_SPLIT =>
              if mode_we_i = '1' and mode_req_i = '0' then
                state_reg <= SMT_DRAIN_TO_MERGED;
              end if;

            when SMT_DRAIN_TO_MERGED =>
              if lsu0_busy_i = '0' and lsu1_busy_i = '0' then
                state_reg <= SMT_MERGED;
              end if;
          end case;
        end if;
      end if;
    end process p_fsm;

    -- Route ALU1 flags to GCU1 (bounds-safe for N_ALU_SWAR = 1 elaboration)
    p_froute : process (h1_alu1_fwe_i, h1_alu1_fz_i, h1_alu1_fc_i, h1_alu1_fany_i, h1_alu1_fall_i)
    begin
      gcu1_fwe  <= (others => '0');
      gcu1_fz   <= (others => '0');
      gcu1_fc   <= (others => '0');
      gcu1_fany <= (others => '0');
      gcu1_fall <= (others => '0');
      gcu1_fwe(N_ALU_SWAR - 1)  <= h1_alu1_fwe_i;
      gcu1_fz(N_ALU_SWAR - 1)   <= h1_alu1_fz_i;
      gcu1_fc(N_ALU_SWAR - 1)   <= h1_alu1_fc_i;
      gcu1_fany(N_ALU_SWAR - 1) <= h1_alu1_fany_i;
      gcu1_fall(N_ALU_SWAR - 1) <= h1_alu1_fall_i;
    end process p_froute;

    -- Second lightweight control unit (GCU1) for Hart 1 (G_HART_ID = 1)
    u_gcu1 : entity work.fu_gcu
      generic map (
        G_DIV_EN         => G_DIV_EN,
        G_RF_INDIRECT_EN => G_RF_INDIRECT_EN,
        G_SWAR_NIBBLE_EN => G_SWAR_NIBBLE_EN,
        G_ALU_LATENCY    => G_ALU_LATENCY,
        G_BUNDLE_W       => 64,
        G_TLB_ENTRIES    => 16,
        G_PRIV_EN        => true,
        G_MMU_EN         => false,
        G_SMT_EN         => true,
        G_HART_ID        => 1
      )
      port map (
        clk_i         => clk_i,
        rst_i         => gcu1_rst,
        stall_i       => h1_stall_i or (not split_act_s),
        a_we_i        => h1_a_we_i and split_act_s,
        a_data_i      => h1_a_data_i,
        trig_we_i     => h1_trig_we_i and split_act_s,
        trig_op_i     => h1_trig_op_i,
        trig_b_i      => h1_trig_b_i,
        bundle_val_i  => h1_bundle_val_i and split_act_s,
        repeat_i      => h1_repeat_i,
        halt_i        => h1_halt_i,
        alu_fwe_i     => gcu1_fwe,
        alu_fz_i      => gcu1_fz,
        alu_fc_i      => gcu1_fc,
        alu_fany_i    => gcu1_fany,
        alu_fall_i    => gcu1_fall,
        b0_we_i       => '0',
        b0_data_i     => '0',
        b1_we_i       => h1_b1_we_i and split_act_s,
        b1_data_i     => h1_b1_data_i,
        lsu_wcoll_i   => '0',
        mem_err_i     => '0',
        event_i       => '0',
        flags_o       => gcu1_flags,
        pc_fetch_o    => gcu1_pc_f,
        pc_exec_o     => gcu1_pc_e,
        csr_rdata_o   => gcu1_csr,
        redirect_o    => open,
        rep_hold_o    => open,
        halted_o      => gcu1_halted,
        rf_sink_en_o  => open,
        rf_sink_idx_o => open,
        trap_squash_o => open,
        priv_mode_o   => open,
        satp_o        => open,
        mstatus_sum_o => open,
        mstatus_mxr_o => open,
        sfence_o      => open,
        fence_i_o     => open,
        smt_mode_o    => open,
        hart1_pc_o    => open,
        smt_mode_req_o => open,
        smt_mode_we_o => open
      );

    -- 2-to-1 Round-Robin Arbiters for shared MUL0 and SHIFT0
    u_mul_arb : entity work.smt_arbiter
      port map (
        clk_i    => clk_i,
        rst_i    => rst_i,
        split_i  => split_act_s,
        req0_i   => mul_req0_i,
        req1_i   => mul_req1_i,
        grant0_o => mul_gnt0_o,
        grant1_o => mul_gnt1_o,
        stall0_o => mul_stall0_o,
        stall1_o => mul_stall1_o,
        winner_o => open
      );

    u_shf_arb : entity work.smt_arbiter
      port map (
        clk_i    => clk_i,
        rst_i    => rst_i,
        split_i  => split_act_s,
        req0_i   => shf_req0_i,
        req1_i   => shf_req1_i,
        grant0_o => shf_gnt0_o,
        grant1_o => shf_gnt1_o,
        stall0_o => shf_stall0_o,
        stall1_o => shf_stall1_o,
        winner_o => open
      );
  end generate gen_on;

end architecture rtl;
