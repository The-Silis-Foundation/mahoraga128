-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Global Control Unit (PC, Flags, REPEAT, table_jump, CSRs)
-- 100% Vendor-Independent VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity fu_gcu is
  generic (
    G_DIV_EN         : boolean := FU_DIV_EN;
    G_RF_INDIRECT_EN : boolean := RF_INDIRECT_EN;
    G_SWAR_NIBBLE_EN : boolean := SWAR_NIBBLE_EN;
    G_ALU_LATENCY    : integer range 1 to 2 := 2;
    G_BUNDLE_W       : integer := 128;
    G_TLB_ENTRIES    : integer := 16;
    G_PRIV_EN        : boolean := false;
    G_MMU_EN         : boolean := false;
    G_CACHE_EN       : boolean := false;
    G_ICACHE_KB      : natural := 4;
    G_DCACHE_KB      : natural := 4;
    G_ATOMIC_EN      : boolean := false;
    G_BP_EN          : boolean := false;
    G_BTB_ENTRIES    : natural := 64;
    G_SMT_EN         : boolean := false;
    G_HART_ID        : natural := 0
  );
  port (
    clk_i        : in  std_logic;
    rst_i        : in  std_logic;
    stall_i      : in  std_logic;
    -- Transport bus operand/trigger ports
    a_we_i       : in  std_logic;
    a_data_i     : in  xlen_t;
    trig_we_i    : in  std_logic;
    trig_op_i    : in  std_logic_vector(2 downto 0);
    trig_b_i     : in  xlen_t;
    -- Bundle-level control from decoded instruction
    bundle_val_i : in  std_logic;
    repeat_i     : in  std_logic_vector(3 downto 0);
    halt_i       : in  std_logic;
    -- Flag updates from ALU_SWAR units (0..N_ALU_SWAR-1)
    alu_fwe_i    : in  std_logic_vector(0 to N_ALU_SWAR-1);
    alu_fz_i     : in  std_logic_vector(0 to N_ALU_SWAR-1);
    alu_fc_i     : in  std_logic_vector(0 to N_ALU_SWAR-1);
    alu_fany_i   : in  std_logic_vector(0 to N_ALU_SWAR-1);
    alu_fall_i   : in  std_logic_vector(0 to N_ALU_SWAR-1);
    -- Native BOOL_RF write ports (from transport buses DST_B0 / DST_B1)
    b0_we_i      : in  std_logic := '0';
    b0_data_i    : in  std_logic := '0';
    b1_we_i      : in  std_logic := '0';
    b1_data_i    : in  std_logic := '0';
    -- Diagnostic / fault inputs
    lsu_wcoll_i       : in  std_logic;
    mem_err_i         : in  std_logic;
    event_i           : in  std_logic;
    -- Optional Privilege / Trap / IRQ inputs (used when G_PRIV_EN = true)
    irq_timer_i       : in  std_logic := '0';
    irq_ext_i         : in  std_logic := '0';
    fu_busy_i         : in  std_logic := '0';
    imem_fault_i      : in  std_logic := '0';
    imem_fault_addr_i : in  xlen_t := (others => '0');
    dmem_fault_i      : in  std_logic := '0';
    dmem_fault_we_i   : in  std_logic := '0';
    dmem_fault_addr_i : in  xlen_t := (others => '0');
    -- Outputs to buses & fetch pipeline
    flags_o           : out flags_t;
    pc_fetch_o        : out xlen_t;
    pc_exec_o         : out xlen_t;
    csr_rdata_o       : out xlen_t;
    redirect_o        : out std_logic;
    rep_hold_o        : out std_logic;
    halted_o          : out std_logic;
    rf_sink_en_o      : out std_logic;
    rf_sink_idx_o     : out rf_idx_t;
    trap_squash_o     : out std_logic;
    priv_mode_o       : out std_logic_vector(1 downto 0);
    satp_o            : out xlen_t;
    mstatus_sum_o     : out std_logic;
    mstatus_mxr_o     : out std_logic;
    sfence_o          : out std_logic;
    fence_i_o         : out std_logic;
    -- Optional SMT hooks (used only when G_SMT_EN = true)
    smt_mode_o        : out std_logic;
    hart1_pc_o        : out xlen_t;
    smt_mode_req_o    : out std_logic;
    smt_mode_we_o     : out std_logic
  );
end entity fu_gcu;

architecture rtl of fu_gcu is
  constant PC_INC : unsigned(XLEN-1 downto 0) := to_unsigned(G_BUNDLE_W / 8, XLEN);

  -- CSR Addresses
  constant CSR_STATUS  : natural := CSR_STATUS_ADDR;
  constant CSR_FLAGS   : natural := CSR_FLAGS_ADDR;
  constant CSR_LINK    : natural := CSR_LINK_ADDR;
  constant CSR_RF_SINK : natural := CSR_RF_SINK_ADDR;
  constant CSR_MFEAT0  : natural := CSR_MFEAT0_ADDR;
  constant CSR_MFEAT1  : natural := CSR_MFEAT1_ADDR;
  -- v1+ Context Window CSR Range (0x40..0x5F) reserved for precise fault/IRQ save-restore

  signal op_a_reg        : xlen_t := (others => '0');
  signal pc_fetch_reg    : xlen_t := (others => '0');
  signal pc_exec_reg     : xlen_t := (others => '0');
  signal link_reg        : xlen_t := (others => '0');
  signal tbl_base_reg    : xlen_t := (others => '0');
  signal tbl_stride_reg  : unsigned(3 downto 0) := to_unsigned(4, 4);
  signal tbl_jump_pend   : std_logic := '0';
  signal tbl_idx_reg     : xlen_t := (others => '0');
  signal rf_sink_en_reg  : std_logic := '0';
  signal rf_sink_idx_reg : rf_idx_t := (others => '0');

  signal flags_reg      : flags_t := FLAGS_ZERO;
  signal rep_cnt_reg    : unsigned(3 downto 0) := (others => '0');
  signal halted_reg     : std_logic := '0';
  signal wcoll_sticky   : std_logic := '0';
  signal err_sticky     : std_logic := '0';
  signal csr_rdata_reg  : xlen_t := (others => '0');

  -- Registered redirect pipeline (matches 1-cycle registered FU boundary)
  signal redir_pend_reg : std_logic := '0';
  signal redir_pc_reg   : xlen_t := (others => '0');

  -- Privilege / Trap CSRs (active only when G_PRIV_EN = true)
  constant SSTATUS_MASK : xlen_t := std_logic_vector(to_unsigned(16#C0122#, XLEN)); -- SIE(1), SPIE(5), SPP(8), SUM(18), MXR(19)
  signal priv_mode_reg  : std_logic_vector(1 downto 0) := PRIV_M;
  signal mstatus_reg    : xlen_t := (others => '0');
  signal mtvec_reg      : xlen_t := (others => '0');
  signal mepc_reg       : xlen_t := (others => '0');
  signal mcause_reg     : xlen_t := (others => '0');
  signal mtval_reg      : xlen_t := (others => '0');
  signal mie_reg        : xlen_t := (others => '0');
  signal mscratch_reg   : xlen_t := (others => '0');
  signal medeleg_reg    : xlen_t := (others => '0');
  signal mideleg_reg    : xlen_t := (others => '0');
  signal stvec_reg      : xlen_t := (others => '0');
  signal sepc_reg       : xlen_t := (others => '0');
  signal scause_reg     : xlen_t := (others => '0');
  signal stval_reg      : xlen_t := (others => '0');
  signal sscratch_reg   : xlen_t := (others => '0');
  signal satp_reg       : xlen_t := (others => '0');
  signal sfence_reg     : std_logic := '0';
  signal fence_i_reg    : std_logic := '0';
  signal smt_mode_reg   : std_logic := '0';
  signal hart1_pc_reg   : xlen_t := (others => '0');
  signal smt_mode_we_r  : std_logic := '0';
  signal trap_squash_c  : std_logic := '0';
  signal trap_to_s_c    : std_logic := '0';
  signal trap_cause_c   : natural range 0 to 15 := 0;
  signal trap_is_irq_c  : std_logic := '0';
  signal trap_tval_c    : xlen_t := (others => '0');

  -- Optional BTB + 2-bit saturating predictor (used only when G_BP_EN = true)
  function bp_clog2(n : natural) return natural is
    variable v : natural := 0;
    variable r : natural := 1;
  begin
    while r < n loop
      r := r * 2;
      v := v + 1;
    end loop;
    return v;
  end function;
  constant BP_OFF_BITS : natural := bp_clog2(G_BUNDLE_W / 8);
  constant BP_IDX_BITS : natural := bp_clog2(G_BTB_ENTRIES);
  type btb_xlen_arr_t is array (0 to G_BTB_ENTRIES - 1) of xlen_t;
  type btb_ctr_arr_t  is array (0 to G_BTB_ENTRIES - 1) of std_logic_vector(1 downto 0);
  -- Split valid bits (reset/FENCE.I-cleared FFs) from tag/target/ctr arrays
  -- (no reset -> textbook distributed LUTRAM inference in Vivado/Yosys).
  signal btb_valid_reg   : std_logic_vector(0 to G_BTB_ENTRIES - 1) := (others => '0');
  signal btb_tag_ram     : btb_xlen_arr_t := (others => (others => '0'));
  signal btb_tgt_ram     : btb_xlen_arr_t := (others => (others => '0'));
  signal btb_ctr_ram     : btb_ctr_arr_t  := (others => "10");
  signal bp_we_s         : std_logic := '0';
  signal bp_widx_s       : natural range 0 to G_BTB_ENTRIES - 1 := 0;
  signal bp_wtag_s       : xlen_t := (others => '0');
  signal bp_wtgt_s       : xlen_t := (others => '0');
  signal bp_wctr_s       : std_logic_vector(1 downto 0) := "10";
  signal pred_taken_reg  : std_logic := '0';
  signal pred_target_reg : xlen_t := (others => '0');
  signal pred_pc_reg     : xlen_t := (others => '0');

  function build_mfeat0 return xlen_t is
    variable v : std_logic_vector(31 downto 0) := (others => '0');
  begin
    v(31 downto 24) := std_logic_vector(to_unsigned(XLEN, 8));
    v(23 downto 16) := std_logic_vector(to_unsigned(NUM_BUSES, 8));
    v(15 downto 12) := std_logic_vector(to_unsigned(N_ALU_SWAR, 4));
    v(11 downto 8)  := std_logic_vector(to_unsigned(N_LSU, 4));
    v(7 downto 4)   := std_logic_vector(to_unsigned(N_SHIFT_PERM, 4));
    v(3 downto 0)   := std_logic_vector(to_unsigned(N_MUL_DIV, 4));
    return std_logic_vector(resize(unsigned(v), XLEN));
  end function;

  function build_mfeat1 return xlen_t is
    variable v : std_logic_vector(31 downto 0) := (others => '0');
  begin
    if G_RF_INDIRECT_EN then v(0) := '1'; end if;
    if G_DIV_EN         then v(1) := '1'; end if;
    if G_SWAR_NIBBLE_EN then v(2) := '1'; end if;
    if FU_AMO_EN      then v(3) := '1'; end if;
    if FU_MMU_EN      then v(4) := '1'; end if;
    if FU_FPU_F_EN    then v(5) := '1'; end if;
    if FU_FPU_D_EN    then v(6) := '1'; end if;
    if FU_TIMED_IO_EN then v(7) := '1'; end if;
    if G_PRIV_EN      then v(8) := '1'; end if;
    if G_MMU_EN       then v(9) := '1'; end if;
    v(15 downto 8) := std_logic_vector(to_unsigned(RF_NUM_REGS, 8));
    v(23 downto 16) := std_logic_vector(to_unsigned(N_GCU, 8));
    return std_logic_vector(resize(unsigned(v), XLEN));
  end function;

  function build_march_cfg0 return xlen_t is
    variable v : std_logic_vector(31 downto 0) := (others => '0');
  begin
    if XLEN = 64 then v(3 downto 0) := x"1"; else v(3 downto 0) := x"0"; end if;
    v(7 downto 4)   := std_logic_vector(to_unsigned(NUM_BUSES, 4));
    if G_BUNDLE_W = 64 then v(9 downto 8) := "00"; else v(9 downto 8) := "01"; end if;
    v(11 downto 10) := std_logic_vector(to_unsigned(G_ALU_LATENCY, 2));
    v(19 downto 12) := std_logic_vector(to_unsigned(RF_NUM_REGS, 8));
    if G_RF_INDIRECT_EN then v(20) := '1'; end if;
    v(21) := '1'; -- native BOOL_RF (B0/B1) present
    return std_logic_vector(resize(unsigned(v), XLEN));
  end function;

  function build_march_cfg1 return xlen_t is
    variable v : std_logic_vector(31 downto 0) := (others => '0');
  begin
    v(3 downto 0)   := std_logic_vector(to_unsigned(N_ALU_SWAR, 4));
    v(7 downto 4)   := std_logic_vector(to_unsigned(N_LSU, 4));
    v(11 downto 8)  := std_logic_vector(to_unsigned(N_MUL_DIV, 4));
    if G_DIV_EN then v(12) := '1'; end if;
    v(15 downto 13) := std_logic_vector(to_unsigned(N_SHIFT_PERM, 3));
    if G_SWAR_NIBBLE_EN then
      v(19 downto 16) := std_logic_vector(to_unsigned(8, 4));
    else
      v(19 downto 16) := std_logic_vector(to_unsigned(4, 4));
    end if;
    if FU_FPU_F_EN then v(23 downto 20) := x"1"; else v(23 downto 20) := x"0"; end if;
    v(24) := '1'; -- 2-stage hardware PEXT present
    return std_logic_vector(resize(unsigned(v), XLEN));
  end function;

  function build_march_cfg2 return xlen_t is
    variable v : std_logic_vector(31 downto 0) := (others => '0');
  begin
    if G_MMU_EN then
      if XLEN = 64 then v(1 downto 0) := "10"; else v(1 downto 0) := "01"; end if;
      v(7 downto 2) := std_logic_vector(to_unsigned(G_TLB_ENTRIES, 6));
    end if;
    if G_CACHE_EN then
      v(15 downto 8)  := std_logic_vector(to_unsigned(G_ICACHE_KB, 8));
      v(23 downto 16) := std_logic_vector(to_unsigned(G_DCACHE_KB, 8));
    end if;
    if G_PRIV_EN   then v(24) := '1'; end if;
    if G_ATOMIC_EN or FU_AMO_EN then v(25) := '1'; end if;
    if G_BP_EN     then v(26) := '1'; end if;
    if G_SMT_EN    then v(27) := '1'; end if;
    return std_logic_vector(resize(unsigned(v), XLEN));
  end function;

  function build_march_cfg3 return xlen_t is
    variable v : std_logic_vector(31 downto 0) := (others => '0');
  begin
    v(15 downto 0)  := x"0070"; -- ARCH_REV v0.7.0
    v(19 downto 16) := std_logic_vector(to_unsigned(G_HART_ID, 4));
    return std_logic_vector(resize(unsigned(v), XLEN));
  end function;

begin

  flags_o     <= flags_reg;
  pc_fetch_o  <= pc_fetch_reg;
  pc_exec_o   <= pc_exec_reg;
  csr_rdata_o <= csr_rdata_reg;
  redirect_o  <= redir_pend_reg;
  rep_hold_o    <= '1' when (rep_cnt_reg = 1) else '0'; -- signals last repeat cycle
  halted_o      <= halted_reg;
  rf_sink_en_o  <= rf_sink_en_reg;
  rf_sink_idx_o <= rf_sink_idx_reg;
  trap_squash_o <= trap_squash_c when G_PRIV_EN else '0';
  priv_mode_o   <= priv_mode_reg when G_PRIV_EN else PRIV_M;
  satp_o        <= satp_reg when G_MMU_EN else (others => '0');
  mstatus_sum_o <= mstatus_reg(18) when G_PRIV_EN else '0';
  mstatus_mxr_o <= mstatus_reg(19) when G_PRIV_EN else '0';
  sfence_o      <= sfence_reg when G_MMU_EN else '0';
  fence_i_o     <= fence_i_reg;
  smt_mode_o    <= smt_mode_reg when G_SMT_EN else '0';
  hart1_pc_o    <= hart1_pc_reg when G_SMT_EN else (others => '0');
  smt_mode_req_o <= op_a_reg(0) when G_SMT_EN else '0';
  smt_mode_we_o <= smt_mode_we_r when G_SMT_EN else '0';

  -- Combinational precise-trap detection (active only when G_PRIV_EN = true)
  p_trap_eval : process (all)
    variable v_csr   : natural;
    variable v_fire  : boolean;
    variable v_irq   : std_logic;
    variable v_cause : natural range 0 to 15;
    variable v_tval  : xlen_t;
    variable v_to_s  : boolean;
    variable v_m_irq_en : boolean;
  begin
    v_fire  := false;
    v_irq   := '0';
    v_cause := 0;
    v_tval  := (others => '0');
    v_to_s  := false;

    if G_PRIV_EN and stall_i = '0' and halted_reg = '0' and bundle_val_i = '1' then
      v_csr := to_integer(unsigned(trig_b_i(7 downto 0)));
      v_m_irq_en := (priv_mode_reg /= PRIV_M) or (mstatus_reg(3) = '1');

      -- 1. Synchronous traps (highest priority, precise squash of faulting bundle)
      if imem_fault_i = '1' then
        v_fire  := true;
        if G_MMU_EN then
          v_cause := 12; -- Instruction page fault
          v_tval  := imem_fault_addr_i;
        else
          v_cause := 0;
          v_tval  := pc_exec_reg;
        end if;
      elsif dmem_fault_i = '1' then
        v_fire  := true;
        if G_MMU_EN then
          if dmem_fault_we_i = '1' then
            v_cause := 15; -- Store/AMO page fault
          else
            v_cause := 13; -- Load page fault
          end if;
        else
          v_cause := 5;
        end if;
        v_tval  := dmem_fault_addr_i;
      elsif trig_we_i = '1' and trig_op_i = GCU_OP_SYS then
        if trig_b_i(2 downto 0) = "000" then -- ECALL
          v_fire := true;
          if priv_mode_reg = PRIV_U then
            v_cause := 8;
          elsif priv_mode_reg = PRIV_S then
            v_cause := 9;
          else
            v_cause := 11;
          end if;
        elsif trig_b_i(2 downto 0) = "001" then -- EBREAK
          v_fire  := true;
          v_cause := 3;
          v_tval  := pc_exec_reg;
        elsif trig_b_i(2 downto 0) = "010" and priv_mode_reg /= PRIV_M then -- MRET priv violation
          v_fire  := true;
          v_cause := 2;
          v_tval  := trig_b_i;
        elsif trig_b_i(2 downto 0) = "011" and priv_mode_reg = PRIV_U then -- SRET priv violation
          v_fire  := true;
          v_cause := 2;
          v_tval  := trig_b_i;
        elsif trig_b_i(2 downto 0) = "100" and priv_mode_reg = PRIV_U then -- SFENCE.VMA priv violation
          v_fire  := true;
          v_cause := 2;
          v_tval  := trig_b_i;
        end if;
      elsif trig_we_i = '1' and (trig_op_i = GCU_OP_CSR_RD or trig_op_i = GCU_OP_CSR_WR) then
        if v_csr >= CSR_MARCH_CFG0_ADDR and v_csr <= CSR_MARCH_CFG3_ADDR then
          if trig_op_i = GCU_OP_CSR_WR or priv_mode_reg = PRIV_U then
            v_fire  := true;
            v_cause := 2;
            v_tval  := std_logic_vector(to_unsigned(v_csr, XLEN));
          end if;
        elsif v_csr >= 16#40# and v_csr <= 16#4F# and priv_mode_reg /= PRIV_M then
          v_fire  := true;
          v_cause := 2;
          v_tval  := std_logic_vector(to_unsigned(v_csr, XLEN));
        elsif v_csr >= 16#50# and v_csr <= 16#5F# and priv_mode_reg = PRIV_U then
          v_fire  := true;
          v_cause := 2;
          v_tval  := std_logic_vector(to_unsigned(v_csr, XLEN));
        end if;
      -- 2. Asynchronous IRQs on clean non-branch, non-REPEAT, drained-FU boundaries
      elsif redir_pend_reg = '0' and tbl_jump_pend = '0' and rep_cnt_reg = 0 and
            unsigned(repeat_i) = 0 and fu_busy_i = '0' then
        if irq_ext_i = '1' and mie_reg(11) = '1' and v_m_irq_en then
          v_fire  := true;
          v_irq   := '1';
          v_cause := 11;
        elsif irq_timer_i = '1' and mie_reg(7) = '1' and v_m_irq_en then
          v_fire  := true;
          v_irq   := '1';
          v_cause := 7;
        end if;
      end if;

      if v_fire and priv_mode_reg /= PRIV_M then
        if v_irq = '1' and mideleg_reg(v_cause) = '1' then
          v_to_s := true;
        elsif v_irq = '0' and medeleg_reg(v_cause) = '1' then
          v_to_s := true;
        end if;
      end if;
    end if;

    trap_squash_c <= '1' when v_fire else '0';
    trap_to_s_c   <= '1' when v_to_s else '0';
    trap_cause_c  <= v_cause;
    trap_is_irq_c <= v_irq;
    trap_tval_c   <= v_tval;
  end process p_trap_eval;

  process (clk_i)
    variable v_csr_addr  : natural;
    variable v_status    : xlen_t;
    variable v_flags_v   : xlen_t;
    variable v_target    : xlen_t;
    variable v_trig_br   : boolean;
    variable v_bp_idx_ex : natural range 0 to G_BTB_ENTRIES - 1;
    variable v_bp_idx_fe : natural range 0 to G_BTB_ENTRIES - 1;
    variable v_bp_hit_fe : boolean;
    variable v_bp_tgt_fe : xlen_t;
    variable v_bp_hit_ok : boolean;
    variable v_bp_mispr  : boolean;
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        op_a_reg       <= (others => '0');
        pc_fetch_reg   <= (others => '0');
        pc_exec_reg    <= (others => '0');
        link_reg       <= (others => '0');
        tbl_base_reg    <= (others => '0');
        tbl_stride_reg  <= to_unsigned(4, 4);
        tbl_jump_pend   <= '0';
        tbl_idx_reg     <= (others => '0');
        rf_sink_en_reg  <= '0';
        rf_sink_idx_reg <= (others => '0');
        flags_reg      <= FLAGS_ZERO;
        rep_cnt_reg    <= (others => '0');
        halted_reg     <= '0';
        wcoll_sticky   <= '0';
        err_sticky     <= '0';
        csr_rdata_reg  <= (others => '0');
        redir_pend_reg <= '0';
        redir_pc_reg   <= (others => '0');
        priv_mode_reg  <= PRIV_M;
        mstatus_reg    <= (others => '0');
        mtvec_reg      <= (others => '0');
        mepc_reg       <= (others => '0');
        mcause_reg     <= (others => '0');
        mtval_reg      <= (others => '0');
        mie_reg        <= (others => '0');
        mscratch_reg   <= (others => '0');
        medeleg_reg    <= (others => '0');
        mideleg_reg    <= (others => '0');
        stvec_reg      <= (others => '0');
        sepc_reg       <= (others => '0');
        scause_reg     <= (others => '0');
        stval_reg      <= (others => '0');
        sscratch_reg   <= (others => '0');
        satp_reg       <= (others => '0');
        sfence_reg     <= '0';
        fence_i_reg    <= '0';
        smt_mode_reg   <= '0';
        hart1_pc_reg   <= (others => '0');
        smt_mode_we_r  <= '0';
        btb_valid_reg  <= (others => '0');
        bp_we_s        <= '0';
        pred_taken_reg <= '0';
        pred_target_reg <= (others => '0');
        pred_pc_reg    <= (others => '0');
      else
        -- Latch sticky diagnostics
        if lsu_wcoll_i = '1' then
          wcoll_sticky <= '1';
        end if;
        if mem_err_i = '1' then
          err_sticky <= '1';
        end if;

        if stall_i = '0' then
          -- Update architectural flags & native BOOL_RF
        flags_reg.event <= event_i;
        for i in N_ALU_SWAR-1 downto 0 loop
          if alu_fwe_i(i) = '1' then
            flags_reg.z     <= alu_fz_i(i);
            flags_reg.c     <= alu_fc_i(i);
            flags_reg.any_f <= alu_fany_i(i);
            flags_reg.all_f <= alu_fall_i(i);
          end if;
        end loop;
        if b0_we_i = '1' and (not G_PRIV_EN or trap_squash_c = '0') then
          flags_reg.b0 <= b0_data_i;
        end if;
        if b1_we_i = '1' and (not G_PRIV_EN or trap_squash_c = '0') then
          flags_reg.b1 <= b1_data_i;
        end if;

        if a_we_i = '1' then
          op_a_reg <= a_data_i;
        end if;

        -- Default clear redirect, sfence, fence.i, bp & smt pulses
        redir_pend_reg <= '0';
        tbl_jump_pend  <= '0';
        sfence_reg     <= '0';
        fence_i_reg    <= '0';
        smt_mode_we_r  <= '0';
        bp_we_s        <= '0';
        v_trig_br      := false;
        v_target       := trig_b_i;
        v_bp_hit_ok    := false;
        v_bp_mispr     := false;
        if G_BP_EN then
          v_bp_idx_ex := to_integer(unsigned(pc_exec_reg(BP_OFF_BITS + BP_IDX_BITS - 1 downto BP_OFF_BITS)));
        else
          v_bp_idx_ex := 0;
        end if;

        -- Trap entry (highest priority when G_PRIV_EN = true)
        if G_PRIV_EN and trap_squash_c = '1' then
          if trap_to_s_c = '1' then
            sepc_reg   <= pc_exec_reg;
            scause_reg <= xlen_t'(XLEN-1 => trap_is_irq_c, others => '0') or std_logic_vector(to_unsigned(trap_cause_c, XLEN));
            stval_reg  <= trap_tval_c;
            mstatus_reg(5) <= mstatus_reg(1); -- SPIE <= SIE
            mstatus_reg(1) <= '0';            -- SIE <= 0
            mstatus_reg(8) <= priv_mode_reg(0); -- SPP <= priv[0]
            priv_mode_reg  <= PRIV_S;
            v_target       := stvec_reg;
          else
            mepc_reg   <= pc_exec_reg;
            mcause_reg <= xlen_t'(XLEN-1 => trap_is_irq_c, others => '0') or std_logic_vector(to_unsigned(trap_cause_c, XLEN));
            mtval_reg  <= trap_tval_c;
            mstatus_reg(7) <= mstatus_reg(3);           -- MPIE <= MIE
            mstatus_reg(3) <= '0';                      -- MIE <= 0
            mstatus_reg(12 downto 11) <= priv_mode_reg; -- MPP <= priv
            priv_mode_reg  <= PRIV_M;
            v_target       := mtvec_reg;
          end if;
          redir_pend_reg <= '1';
          redir_pc_reg   <= v_target;
          v_trig_br      := true;
          if G_BP_EN then
            pred_taken_reg <= '0';
          end if;
        -- Stage 2 of registered TBL_JUMP (breaks RF->BUS6->shift+add->PC path)
        elsif tbl_jump_pend = '1' then
          v_target := std_logic_vector(
            unsigned(tbl_base_reg) + shift_left(unsigned(tbl_idx_reg), to_integer(tbl_stride_reg))
          );
          redir_pend_reg <= '1';
          redir_pc_reg   <= v_target;
          v_trig_br      := true;
        -- GCU Trigger operations
        elsif trig_we_i = '1' then
          case trig_op_i is
            when GCU_OP_JUMP =>
              if G_BP_EN then
                btb_valid_reg(v_bp_idx_ex) <= '1';
                bp_we_s   <= '1';
                bp_widx_s <= v_bp_idx_ex;
                bp_wtag_s <= pc_exec_reg;
                bp_wtgt_s <= v_target;
                if btb_valid_reg(v_bp_idx_ex) = '1' and btb_tag_ram(v_bp_idx_ex) = pc_exec_reg then
                  if btb_ctr_ram(v_bp_idx_ex) /= "11" then
                    bp_wctr_s <= std_logic_vector(unsigned(btb_ctr_ram(v_bp_idx_ex)) + 1);
                  else
                    bp_wctr_s <= "11";
                  end if;
                else
                  bp_wctr_s <= "10";
                end if;
                if pred_taken_reg = '1' and pred_pc_reg = pc_exec_reg and pred_target_reg = v_target then
                  -- Correctly predicted taken: zero redirect bubble!
                  v_bp_hit_ok := true;
                else
                  redir_pend_reg <= '1';
                  redir_pc_reg   <= v_target;
                  v_trig_br      := true;
                end if;
              else
                redir_pend_reg <= '1';
                redir_pc_reg   <= v_target;
                v_trig_br      := true;
              end if;

            when GCU_OP_CALL =>
              link_reg       <= std_logic_vector(unsigned(pc_exec_reg) + PC_INC);
              redir_pend_reg <= '1';
              redir_pc_reg   <= v_target;
              v_trig_br      := true;

            when GCU_OP_TBL_BASE =>
              tbl_base_reg   <= trig_b_i;
              tbl_stride_reg <= unsigned(op_a_reg(3 downto 0));

            when GCU_OP_TBL_JUMP =>
              tbl_jump_pend <= '1';
              tbl_idx_reg   <= trig_b_i;

            when GCU_OP_CSR_RD =>
              v_csr_addr := to_integer(unsigned(trig_b_i(7 downto 0)));
              case v_csr_addr is
                when CSR_STATUS =>
                  v_status := (others => '0');
                  v_status(0) := wcoll_sticky;
                  v_status(1) := halted_reg;
                  v_status(2) := err_sticky;
                  csr_rdata_reg <= v_status;
                when CSR_FLAGS =>
                  v_flags_v := (others => '0');
                  v_flags_v(0) := flags_reg.z;
                  v_flags_v(1) := flags_reg.c;
                  v_flags_v(2) := flags_reg.any_f;
                  v_flags_v(3) := flags_reg.all_f;
                  v_flags_v(4) := flags_reg.event;
                  v_flags_v(5) := flags_reg.b0;
                  v_flags_v(6) := flags_reg.b1;
                  csr_rdata_reg <= v_flags_v;
                when CSR_LINK =>
                  csr_rdata_reg <= link_reg;
                when CSR_RF_SINK =>
                  csr_rdata_reg <= (others => '0');
                  csr_rdata_reg(6) <= rf_sink_en_reg;
                  csr_rdata_reg(RF_ADDR_W-1 downto 0) <= rf_sink_idx_reg;
                when CSR_MFEAT0 =>
                  csr_rdata_reg <= build_mfeat0;
                when CSR_MFEAT1 =>
                  csr_rdata_reg <= build_mfeat1;
                when CSR_MSTATUS_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mstatus_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MTVEC_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mtvec_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MEPC_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mepc_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MCAUSE_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mcause_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MTVAL_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mtval_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MIE_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mie_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MIP_ADDR =>
                  if G_PRIV_EN then
                    csr_rdata_reg <= (others => '0');
                    csr_rdata_reg(7)  <= irq_timer_i;
                    csr_rdata_reg(11) <= irq_ext_i;
                  else
                    csr_rdata_reg <= (others => '0');
                  end if;
                when CSR_MSCRATCH_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mscratch_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MEDELEG_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= medeleg_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MIDELEG_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mideleg_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_MARCH_CFG0_ADDR =>
                  csr_rdata_reg <= build_march_cfg0;
                when CSR_MARCH_CFG1_ADDR =>
                  csr_rdata_reg <= build_march_cfg1;
                when CSR_MARCH_CFG2_ADDR =>
                  csr_rdata_reg <= build_march_cfg2;
                when CSR_MARCH_CFG3_ADDR =>
                  csr_rdata_reg <= build_march_cfg3;
                when CSR_SMT_MODE_ADDR =>
                  if G_SMT_EN then
                    csr_rdata_reg    <= (others => '0');
                    csr_rdata_reg(0) <= smt_mode_reg;
                  else
                    csr_rdata_reg <= (others => '0');
                  end if;
                when CSR_HART1_PC_ADDR =>
                  if G_SMT_EN then csr_rdata_reg <= hart1_pc_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_SSTATUS_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= mstatus_reg and SSTATUS_MASK; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_STVEC_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= stvec_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_SEPC_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= sepc_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_SCAUSE_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= scause_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_STVAL_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= stval_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_SSCRATCH_ADDR =>
                  if G_PRIV_EN then csr_rdata_reg <= sscratch_reg; else csr_rdata_reg <= (others => '0'); end if;
                when CSR_SATP_ADDR =>
                  if G_MMU_EN then csr_rdata_reg <= satp_reg; else csr_rdata_reg <= (others => '0'); end if;
                when others =>
                  csr_rdata_reg <= (others => '0');
              end case;

            when GCU_OP_CSR_WR =>
              if G_PRIV_EN then
                v_csr_addr := to_integer(unsigned(trig_b_i(7 downto 0)));
              else
                v_csr_addr := to_integer(unsigned(trig_b_i(4 downto 0)));
              end if;
              if v_csr_addr = CSR_STATUS then
                if op_a_reg(0) = '0' then
                  wcoll_sticky <= '0';
                end if;
                if op_a_reg(2) = '0' then
                  err_sticky <= '0';
                end if;
              elsif v_csr_addr = CSR_FLAGS then
                flags_reg.b0 <= op_a_reg(5);
                flags_reg.b1 <= op_a_reg(6);
              elsif v_csr_addr = CSR_RF_SINK then
                rf_sink_en_reg  <= op_a_reg(6);
                rf_sink_idx_reg <= op_a_reg(RF_ADDR_W-1 downto 0);
              elsif G_PRIV_EN then
                case v_csr_addr is
                  when CSR_MSTATUS_ADDR  => mstatus_reg  <= op_a_reg;
                  when CSR_MTVEC_ADDR    => mtvec_reg    <= op_a_reg;
                  when CSR_MEPC_ADDR     => mepc_reg     <= op_a_reg;
                  when CSR_MCAUSE_ADDR   => mcause_reg   <= op_a_reg;
                  when CSR_MTVAL_ADDR    => mtval_reg    <= op_a_reg;
                  when CSR_MIE_ADDR      => mie_reg      <= op_a_reg;
                  when CSR_MSCRATCH_ADDR => mscratch_reg <= op_a_reg;
                  when CSR_MEDELEG_ADDR  => medeleg_reg  <= op_a_reg;
                  when CSR_MIDELEG_ADDR  => mideleg_reg  <= op_a_reg;
                  when CSR_SSTATUS_ADDR  => mstatus_reg  <= (mstatus_reg and (not SSTATUS_MASK)) or (op_a_reg and SSTATUS_MASK);
                  when CSR_STVEC_ADDR    => stvec_reg    <= op_a_reg;
                  when CSR_SEPC_ADDR     => sepc_reg     <= op_a_reg;
                  when CSR_SCAUSE_ADDR   => scause_reg   <= op_a_reg;
                  when CSR_STVAL_ADDR    => stval_reg    <= op_a_reg;
                  when CSR_SSCRATCH_ADDR => sscratch_reg <= op_a_reg;
                  when CSR_SATP_ADDR     => if G_MMU_EN then satp_reg <= op_a_reg; end if;
                  when CSR_SMT_MODE_ADDR =>
                    if G_SMT_EN then
                      smt_mode_reg  <= op_a_reg(0);
                      smt_mode_we_r <= '1';
                    end if;
                  when CSR_HART1_PC_ADDR => if G_SMT_EN then hart1_pc_reg <= op_a_reg; end if;
                  when others => null;
                end case;
              end if;

            when GCU_OP_SYS =>
              if G_PRIV_EN then
                if trig_b_i(2 downto 0) = "010" and priv_mode_reg = PRIV_M then -- MRET
                  v_target       := mepc_reg;
                  priv_mode_reg  <= mstatus_reg(12 downto 11);
                  mstatus_reg(3) <= mstatus_reg(7); -- MIE <= MPIE
                  mstatus_reg(7) <= '1';            -- MPIE <= 1
                  mstatus_reg(12 downto 11) <= PRIV_U;
                  redir_pend_reg <= '1';
                  redir_pc_reg   <= v_target;
                  v_trig_br      := true;
                elsif trig_b_i(2 downto 0) = "011" and priv_mode_reg /= PRIV_U then -- SRET
                  v_target       := sepc_reg;
                  priv_mode_reg  <= '0' & mstatus_reg(8);
                  mstatus_reg(1) <= mstatus_reg(5); -- SIE <= SPIE
                  mstatus_reg(5) <= '1';            -- SPIE <= 1
                  mstatus_reg(8) <= '0';            -- SPP <= U
                  redir_pend_reg <= '1';
                  redir_pc_reg   <= v_target;
                  v_trig_br      := true;
                elsif G_MMU_EN and trig_b_i(2 downto 0) = "100" and priv_mode_reg /= PRIV_U then -- SFENCE.VMA
                  sfence_reg <= '1';
                elsif trig_b_i(2 downto 0) = "101" then -- FENCE.I
                  fence_i_reg <= '1';
                  if G_BP_EN then
                    btb_valid_reg  <= (others => '0');
                    bp_we_s        <= '0';
                    pred_taken_reg <= '0';
                  end if;
                end if;
              elsif trig_b_i(2 downto 0) = "101" then -- FENCE.I (also valid when G_PRIV_EN = false)
                fence_i_reg <= '1';
                if G_BP_EN then
                  btb_valid_reg  <= (others => '0');
                  bp_we_s        <= '0';
                  pred_taken_reg <= '0';
                end if;
              end if;

            when others =>
              null;
          end case;
        end if;
        -- Branch predictor mispredict check (predicted taken, actually fell through)
        if G_BP_EN and (not v_bp_hit_ok) and (not v_trig_br) and
           bundle_val_i = '1' and pred_taken_reg = '1' and pred_pc_reg = pc_exec_reg then
          if btb_valid_reg(v_bp_idx_ex) = '1' and btb_tag_ram(v_bp_idx_ex) = pc_exec_reg then
            bp_we_s   <= '1';
            bp_widx_s <= v_bp_idx_ex;
            bp_wtag_s <= btb_tag_ram(v_bp_idx_ex);
            bp_wtgt_s <= btb_tgt_ram(v_bp_idx_ex);
            if btb_ctr_ram(v_bp_idx_ex) /= "00" then
              bp_wctr_s <= std_logic_vector(unsigned(btb_ctr_ram(v_bp_idx_ex)) - 1);
            else
              bp_wctr_s <= "00";
            end if;
          end if;
          v_bp_mispr     := true;
          v_target       := std_logic_vector(unsigned(pc_exec_reg) + PC_INC);
          redir_pend_reg <= '1';
          redir_pc_reg   <= v_target;
          v_trig_br      := true;
        end if;
        end if; -- stall_i = '0'

        -- Halt & PC / REPEAT progression
        if stall_i = '0' and halted_reg = '0' then
          v_bp_hit_fe := false;
          v_bp_tgt_fe := (others => '0');
          if G_BP_EN then
            v_bp_idx_fe := to_integer(unsigned(pc_fetch_reg(BP_OFF_BITS + BP_IDX_BITS - 1 downto BP_OFF_BITS)));
            if btb_valid_reg(v_bp_idx_fe) = '1' and btb_tag_ram(v_bp_idx_fe) = pc_fetch_reg and
               btb_ctr_ram(v_bp_idx_fe)(1) = '1' then
              v_bp_hit_fe := true;
              v_bp_tgt_fe := btb_tgt_ram(v_bp_idx_fe);
            end if;
          end if;

          if v_trig_br then
            -- Branch/mispredict/trap redirect
            rep_cnt_reg  <= (others => '0');
            pc_fetch_reg <= v_target;
            if G_BP_EN then
              pred_taken_reg <= '0';
            end if;
          elsif bundle_val_i = '1' and halt_i = '1' and rep_cnt_reg = 0 then
            halted_reg <= '1';
          elsif bundle_val_i = '1' and rep_cnt_reg /= 0 then
            rep_cnt_reg <= rep_cnt_reg - 1;
            if rep_cnt_reg = 1 then
              -- Last repeat iteration: advance fetch PC
              pc_exec_reg  <= pc_fetch_reg;
              pc_fetch_reg <= std_logic_vector(unsigned(pc_fetch_reg) + PC_INC);
            end if;
          elsif bundle_val_i = '1' and unsigned(repeat_i) /= 0 then
            -- Start REPEAT loop: hold current bundle for repeat_i more cycles
            rep_cnt_reg <= unsigned(repeat_i);
          else
            pc_exec_reg <= pc_fetch_reg;
            if G_BP_EN and v_bp_hit_fe then
              pred_taken_reg  <= '1';
              pred_pc_reg     <= pc_fetch_reg;
              pred_target_reg <= v_bp_tgt_fe;
              pc_fetch_reg    <= v_bp_tgt_fe;
            else
              if G_BP_EN then
                pred_taken_reg <= '0';
              end if;
              pc_fetch_reg <= std_logic_vector(unsigned(pc_fetch_reg) + PC_INC);
            end if;
          end if;
        end if;
      end if;
    end if;
  end process;

  -- Reset-free single-write-port BTB arrays (infers distributed LUTRAM)
  gen_btb_ram : if G_BP_EN generate
    p_btb_ram : process (clk_i)
    begin
      if rising_edge(clk_i) then
        if bp_we_s = '1' then
          btb_tag_ram(bp_widx_s) <= bp_wtag_s;
          btb_tgt_ram(bp_widx_s) <= bp_wtgt_s;
          btb_ctr_ram(bp_widx_s) <= bp_wctr_s;
        end if;
      end if;
    end process p_btb_ram;
  end generate gen_btb_ram;

end architecture rtl;
