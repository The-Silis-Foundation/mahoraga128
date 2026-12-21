-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Flat Transport-Triggered Architecture (TTA-SWAR) Core
-- 100% Vendor-Independent, Strictly Memory-Free VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity mahoraga_core is
  generic (
    G_BUS_SRC_MASK   : bus_mask_t := BUS_MASK_ALL;
    G_BUS_DST_MASK   : bus_mask_t := BUS_MASK_ALL;
    G_FU_DIV_EN      : boolean    := FU_DIV_EN;
    G_RF_INDIRECT_EN : boolean    := RF_INDIRECT_EN;
    G_SWAR_NIBBLE_EN : boolean    := SWAR_NIBBLE_EN;
    G_ALU_LATENCY    : integer range 1 to 2 := 2;
    G_BUNDLE_W       : integer    := 128;
    G_PRIV_EN        : boolean    := false;
    G_MMU_EN         : boolean    := false;
    G_TLB_ENTRIES    : integer    := 16;
    G_CACHE_EN       : boolean    := false;
    G_ICACHE_KB      : natural    := 4;
    G_DCACHE_KB      : natural    := 4;
    G_ATOMIC_EN      : boolean    := false;
    G_BP_EN          : boolean    := false;
    G_BTB_ENTRIES    : natural    := 64;
    G_SMT_EN         : boolean    := false
  );
  port (
    clk_i       : in  std_logic;
    rst_i       : in  std_logic;
    -- Instruction Memory Interface (Memory-Free Boundary)
    imem_req_o  : out imem_req_t;
    imem_rsp_i  : in  imem_rsp_t;
    -- Data Memory Interface (N_LSU Ports)
    dmem_req_o  : out dmem_req_arr_t;
    dmem_rsp_i  : in  dmem_rsp_arr_t;
    -- Diagnostic & Event Inputs
    lsu_wcoll_i       : in  std_logic := '0';
    event_i           : in  std_logic := '0';
    -- Optional Privilege / Trap / IRQ Inputs (used when G_PRIV_EN = true)
    irq_timer_i       : in  std_logic := '0';
    irq_ext_i         : in  std_logic := '0';
    imem_fault_i      : in  std_logic := '0';
    dmem_fault_i      : in  std_logic := '0';
    dmem_fault_addr_i : in  xlen_t := (others => '0');
    -- Status & Trace Outputs (for TB / SoC)
    halted_o    : out std_logic;
    dbg_val_o   : out std_logic;
    dbg_pc_o    : out xlen_t;
    dbg_rf_we_o : out std_logic;
    dbg_rf_wa_o : out rf_idx_t;
    dbg_rf_wd_o : out xlen_t;
    dbg_flags_o : out flags_t;
    dbg_moves_o : out std_logic_vector(NUM_BUSES-1 downto 0);
    fence_i_o   : out std_logic;
    -- Optional second instruction-fetch port for Hart 1 (G_SMT_EN = true)
    imem1_addr_o  : out xlen_t;
    imem1_req_o   : out std_logic;
    imem1_rdata_i : in  std_logic_vector(63 downto 0) := (others => '0');
    imem1_rdy_i   : in  std_logic := '1'
  );
end entity mahoraga_core;

architecture rtl of mahoraga_core is

  -- ---------------------------------------------------------------------------
  -- Pipeline & Decode Signals
  -- ---------------------------------------------------------------------------
  signal if_valid_reg : std_logic := '0';
  signal rep_inst_reg : inst_t := (others => '0');
  signal rep_act_reg  : std_logic := '0';
  signal active_inst  : inst_t;
  signal bundle_val   : std_logic;

  signal fmt_f        : std_logic_vector(1 downto 0);
  signal lane_f       : lane_mode_t;
  signal repeat_f     : std_logic_vector(3 downto 0);
  signal halt_f       : std_logic;
  signal imm_val      : xlen_t;

  -- RF-index field group
  signal rfr_addr     : rf_idx_arr_t(0 to RF_READ_PORTS-1);
  signal rfr_ind      : std_logic_vector(0 to RF_READ_PORTS-1);
  signal rfr_data     : xlen_arr_t(0 to RF_READ_PORTS-1);
  signal rfw_addr     : rf_idx_arr_t(0 to RF_WRITE_PORTS-1);
  signal rfw_ind      : std_logic_vector(0 to RF_WRITE_PORTS-1);
  signal rfw_we       : std_logic_vector(0 to RF_WRITE_PORTS-1);
  signal rfw_data     : xlen_arr_t(0 to RF_WRITE_PORTS-1);
  signal rfw_eff_addr : rf_idx_arr_t(0 to RF_WRITE_PORTS-1);
  signal rf_ind_we    : std_logic;
  signal rf_ind_wdata : xlen_t;

  -- Decoded Per-Bus Moves (sized 0..7 internally for static bounds safety on narrow configs)
  type dst_code_arr_t is array (0 to 7) of natural range 0 to 31;
  type src_sock_arr_t is array (0 to 7) of src_socket_t;
  type grd_arr_t      is array (0 to 7) of guard_t;

  signal bus_guard    : grd_arr_t := (others => GRD_ALWAYS);
  signal bus_src_sock : src_sock_arr_t := (others => SRC_NONE);
  signal bus_dst_code : dst_code_arr_t := (others => 0);
  signal bus_active   : std_logic_vector(7 downto 0) := (others => '0');
  signal bus_data     : xlen_arr_t(0 to 7) := (others => (others => '0'));

  -- FU Result & Control Signals
  signal alu_res      : xlen_arr_t(0 to N_ALU_SWAR-1) := (others => (others => '0'));
  signal alu_res_pad  : xlen_arr_t(0 to 1) := (others => (others => '0'));
  signal alu_fwe      : std_logic_vector(0 to N_ALU_SWAR-1) := (others => '0');
  signal alu_fz       : std_logic_vector(0 to N_ALU_SWAR-1) := (others => '0');
  signal alu_fc       : std_logic_vector(0 to N_ALU_SWAR-1) := (others => '0');
  signal alu_fany     : std_logic_vector(0 to N_ALU_SWAR-1) := (others => '0');
  signal alu_fall     : std_logic_vector(0 to N_ALU_SWAR-1) := (others => '0');

  signal shift_res    : xlen_t := (others => '0');
  signal mul_res      : xlen_t := (others => '0');
  signal lsu_rdata    : xlen_arr_t(0 to N_LSU-1) := (others => (others => '0'));
  signal lsu_rdata_pad : xlen_arr_t(0 to 1) := (others => (others => '0'));
  signal lsu_stall    : std_logic_vector(0 to N_LSU-1) := (others => '0');
  signal lsu_err      : std_logic_vector(0 to N_LSU-1) := (others => '0');

  signal gcu_flags    : flags_t := FLAGS_ZERO;
  signal gcu_pc_fetch : xlen_t := (others => '0');
  signal gcu_pc_exec  : xlen_t := (others => '0');
  signal gcu_csr      : xlen_t := (others => '0');
  signal gcu_redirect : std_logic := '0';
  signal gcu_rep_hold : std_logic := '0';
  signal gcu_halted   : std_logic := '0';
  signal gcu_sink_en   : std_logic := '0';
  signal gcu_sink_idx  : rf_idx_t  := (others => '0');
  signal gcu_trap_sq   : std_logic := '0';
  signal gcu_priv_mode : std_logic_vector(1 downto 0) := PRIV_M;
  signal gcu_satp      : xlen_t := (others => '0');
  signal gcu_sum       : std_logic := '0';
  signal gcu_mxr       : std_logic := '0';
  signal gcu_sfence    : std_logic := '0';
  signal gcu_fence_i   : std_logic := '0';
  signal gcu_smt_mode  : std_logic := '0';
  signal gcu_hart1_pc  : xlen_t := (others => '0');
  signal gcu_smt_req   : std_logic := '0';
  signal gcu_smt_we    : std_logic := '0';
  signal smt_split_act : std_logic := '0';
  signal smt_bar_stall : std_logic := '0';
  signal smt_h1_parked : std_logic := '1';
  signal smt_h1_pc     : xlen_t := (others => '0');
  signal smt_h1_halted : std_logic := '1';
  signal smt_h1_flags  : flags_t := FLAGS_ZERO;
  signal smt_h1_csr    : xlen_t := (others => '0');
  signal smt_mul_gnt0  : std_logic := '0';
  signal smt_mul_gnt1  : std_logic := '0';
  signal smt_mul_stl0  : std_logic := '0';
  signal smt_mul_stl1  : std_logic := '0';
  signal smt_shf_gnt0  : std_logic := '0';
  signal smt_shf_gnt1  : std_logic := '0';
  signal smt_shf_stl0  : std_logic := '0';
  signal smt_shf_stl1  : std_logic := '0';
  signal h1_a_we_s     : std_logic := '0';
  signal h1_trig_we_s  : std_logic := '0';
  signal h1_trig_op_s  : std_logic_vector(2 downto 0) := (others => '0');
  signal h1_mul_req_s  : std_logic := '0';
  signal h1_shf_req_s  : std_logic := '0';
  signal h1_if_val_r   : std_logic := '0';
  signal h1_stall_s    : std_logic := '0';
  signal h1_fmt_s      : std_logic_vector(1 downto 0) := "00";
  signal h1_rep_s      : std_logic_vector(3 downto 0) := (others => '0');
  signal h1_halt_s     : std_logic := '0';
  signal h1_a_data_s   : xlen_t := (others => '0');
  signal h1_trig_b_s   : xlen_t := (others => '0');
  signal shf_twe_eff   : std_logic := '0';
  signal mul_twe_eff   : std_logic := '0';
  signal lsu_resv_clr  : std_logic := '0';
  signal mmu_stall     : std_logic := '0';
  signal mmu_ifault    : std_logic := '0';
  signal mmu_ifaddr    : xlen_t := (others => '0');
  signal mmu_dfault    : std_logic := '0';
  signal mmu_dfwe      : std_logic := '0';
  signal mmu_dfaddr    : xlen_t := (others => '0');
  signal stall_ext     : std_logic;
  signal virt_imem_req : imem_req_t;
  signal lsu0_dmem_req : dmem_req_t;
  signal phys_imem_req : imem_req_t;
  signal phys_dmem0_req: dmem_req_t;
  signal eff_ifault    : std_logic;
  signal eff_ifaddr    : xlen_t;
  signal eff_dfault    : std_logic;
  signal eff_dfaddr    : xlen_t;
  signal rfw_we_eff    : std_logic_vector(0 to RF_WRITE_PORTS-1) := (others => '0');
  signal lsu_twe_eff   : std_logic_vector(0 to N_LSU-1) := (others => '0');
  signal fu_pipe_busy_r : std_logic_vector(1 downto 0) := "00";
  signal fu_busy_s      : std_logic := '0';

  signal stall_core   : std_logic;
  signal any_mem_err  : std_logic;

  -- FU Input Muxes
  signal alu_a_we     : std_logic_vector(0 to 1) := (others => '0');
  signal alu_a_data   : xlen_arr_t(0 to 1) := (others => (others => '0'));
  signal alu_m_we     : std_logic_vector(0 to 1) := (others => '0');
  signal alu_m_data   : xlen_arr_t(0 to 1) := (others => (others => '0'));
  signal alu_trig_we  : std_logic_vector(0 to 1) := (others => '0');
  type op4_arr_t is array (0 to 1) of std_logic_vector(3 downto 0);
  signal alu_trig_op  : op4_arr_t := (others => (others => '0'));
  signal alu_trig_b   : xlen_arr_t(0 to 1) := (others => (others => '0'));

  signal shf_a_we     : std_logic := '0';
  signal shf_a_data   : xlen_t := (others => '0');
  signal shf_c_we     : std_logic := '0';
  signal shf_c_data   : xlen_t := (others => '0');
  signal shf_trig_we  : std_logic := '0';
  signal shf_trig_op  : std_logic_vector(3 downto 0) := (others => '0');
  signal shf_trig_b   : xlen_t := (others => '0');

  signal mul_a_we     : std_logic := '0';
  signal mul_a_data   : xlen_t := (others => '0');
  signal mul_trig_we  : std_logic := '0';
  signal mul_trig_op  : std_logic_vector(3 downto 0) := (others => '0');
  signal mul_trig_b   : xlen_t := (others => '0');

  signal lsu_addr_we  : std_logic_vector(0 to 1) := (others => '0');
  signal lsu_addr_d   : xlen_arr_t(0 to 1) := (others => (others => '0'));
  signal lsu_wdata_we : std_logic_vector(0 to 1) := (others => '0');
  signal lsu_wdata_d  : xlen_arr_t(0 to 1) := (others => (others => '0'));
  signal lsu_trig_we  : std_logic_vector(0 to 1) := (others => '0');
  signal lsu_trig_op  : op4_arr_t := (others => (others => '0'));
  signal lsu_trig_off : xlen_arr_t(0 to 1) := (others => (others => '0'));

  signal gcu_a_we     : std_logic := '0';
  signal gcu_a_data   : xlen_t := (others => '0');
  signal gcu_trig_we  : std_logic := '0';
  signal gcu_trig_op  : std_logic_vector(2 downto 0) := (others => '0');
  signal gcu_trig_b   : xlen_t := (others => '0');
  signal b0_we        : std_logic := '0';
  signal b0_data      : std_logic := '0';
  signal b1_we        : std_logic := '0';
  signal b1_data      : std_logic := '0';

  function decode_g2(g2 : std_logic_vector(1 downto 0)) return guard_t is
  begin
    case g2 is
      when "00"   => return GRD_ALWAYS;
      when "01"   => return GRD_B0;
      when "10"   => return GRD_NB0;
      when others => return GRD_B1;
    end case;
  end function;

begin

  -- Elaboration check: G_BUNDLE_W valid values & narrow-bus requirement
  assert (G_BUNDLE_W = 128) or (G_BUNDLE_W = 64 and NUM_BUSES <= 4)
    report "mahoraga_core: G_BUNDLE_W=64 requires NUM_BUSES <= 4; valid values are 64 or 128"
    severity failure;

  -- ---------------------------------------------------------------------------
  -- Stall, Memory Requests, and Debug Outputs
  -- ---------------------------------------------------------------------------
  -- Elaboration check: G_MMU_EN requires G_PRIV_EN
  assert (not G_MMU_EN) or G_PRIV_EN
    report "mahoraga_core: G_MMU_EN=true requires G_PRIV_EN=true"
    severity failure;
  -- Elaboration check: G_SMT_EN requires 8+ buses, 2+ ALUs, 2+ LSUs, and G_PRIV_EN
  assert (not G_SMT_EN) or (NUM_BUSES >= 8 and N_ALU_SWAR >= 2 and N_LSU >= 2 and G_PRIV_EN)
    report "mahoraga_core: G_SMT_EN=true requires NUM_BUSES>=8, N_ALU_SWAR>=2, N_LSU>=2, G_PRIV_EN=true"
    severity failure;

  stall_ext   <= '1' when (or lsu_stall) = '1' or imem_rsp_i.ready = '0' else '0';
  stall_core  <= (stall_ext or mmu_stall or smt_bar_stall) when G_MMU_EN else (stall_ext or smt_bar_stall);
  any_mem_err <= imem_rsp_i.err or (or lsu_err);

  gen_alu_pad : for i in 0 to N_ALU_SWAR-1 generate
    alu_res_pad(i) <= alu_res(i);
  end generate gen_alu_pad;
  gen_lsu_pad : for i in 0 to N_LSU-1 generate
    lsu_rdata_pad(i) <= lsu_rdata(i);
  end generate gen_lsu_pad;

  virt_imem_req.en   <= '1' when (rst_i = '0' and gcu_halted = '0' and stall_ext = '0') else '0';
  virt_imem_req.addr <= gcu_pc_fetch;
  imem_req_o         <= phys_imem_req when G_MMU_EN else virt_imem_req;
  dmem_req_o(0)      <= phys_dmem0_req when G_MMU_EN else lsu0_dmem_req;

  eff_ifault <= (imem_fault_i or mmu_ifault) when G_MMU_EN else imem_fault_i;
  eff_ifaddr <= mmu_ifaddr when (G_MMU_EN and mmu_ifault = '1') else gcu_pc_exec;
  eff_dfault <= (dmem_fault_i or mmu_dfault) when G_MMU_EN else dmem_fault_i;
  eff_dfaddr <= mmu_dfaddr when (G_MMU_EN and mmu_dfault = '1') else dmem_fault_addr_i;

  gen_mmu32 : if G_MMU_EN and XLEN = 32 generate
    u_mmu : entity work.mmu_sv32
      generic map (
        G_TLB_ENTRIES => G_TLB_ENTRIES
      )
      port map (
        clk_i             => clk_i,
        rst_i             => rst_i,
        satp_i            => gcu_satp,
        priv_mode_i       => gcu_priv_mode,
        mstatus_sum_i     => gcu_sum,
        mstatus_mxr_i     => gcu_mxr,
        sfence_i          => gcu_sfence,
        mem_rdy_i         => (not stall_ext) and dmem_rsp_i(0).ready,
        core_imem_req_i   => virt_imem_req,
        core_dmem0_req_i  => lsu0_dmem_req,
        dmem0_rsp_i       => dmem_rsp_i(0),
        phys_imem_req_o   => phys_imem_req,
        phys_dmem0_req_o  => phys_dmem0_req,
        mmu_stall_o       => mmu_stall,
        imem_fault_o      => mmu_ifault,
        imem_fault_addr_o => mmu_ifaddr,
        dmem_fault_o      => mmu_dfault,
        dmem_fault_we_o   => mmu_dfwe,
        dmem_fault_addr_o => mmu_dfaddr
      );
  end generate gen_mmu32;

  gen_mmu39 : if G_MMU_EN and XLEN = 64 generate
    u_mmu : entity work.mmu_sv39
      generic map (
        G_TLB_ENTRIES => G_TLB_ENTRIES
      )
      port map (
        clk_i             => clk_i,
        rst_i             => rst_i,
        satp_i            => gcu_satp,
        priv_mode_i       => gcu_priv_mode,
        mstatus_sum_i     => gcu_sum,
        mstatus_mxr_i     => gcu_mxr,
        sfence_i          => gcu_sfence,
        mem_rdy_i         => (not stall_ext) and dmem_rsp_i(0).ready,
        core_imem_req_i   => virt_imem_req,
        core_dmem0_req_i  => lsu0_dmem_req,
        dmem0_rsp_i       => dmem_rsp_i(0),
        phys_imem_req_o   => phys_imem_req,
        phys_dmem0_req_o  => phys_dmem0_req,
        mmu_stall_o       => mmu_stall,
        imem_fault_o      => mmu_ifault,
        imem_fault_addr_o => mmu_ifaddr,
        dmem_fault_o      => mmu_dfault,
        dmem_fault_we_o   => mmu_dfwe,
        dmem_fault_addr_o => mmu_dfaddr
      );
  end generate gen_mmu39;

  fence_i_o <= gcu_fence_i;
  lsu_resv_clr <= '1' when (G_PRIV_EN and (gcu_trap_sq = '1' or
                            (gcu_trig_we = '1' and gcu_trig_op = GCU_OP_SYS and
                             (gcu_trig_b(2 downto 0) = "010" or gcu_trig_b(2 downto 0) = "011")))) else '0';

  active_inst <= rep_inst_reg when rep_act_reg = '1' else imem_rsp_i.rdata;
  bundle_val  <= if_valid_reg and (not gcu_redirect) and (not gcu_halted) and (not stall_core);

  halted_o    <= gcu_halted;
  dbg_val_o   <= bundle_val;
  dbg_pc_o    <= gcu_pc_exec;
  dbg_rf_we_o <= rfw_we_eff(0);
  dbg_rf_wa_o <= rfw_eff_addr(0);
  dbg_rf_wd_o <= rfw_data(0);
  dbg_flags_o <= gcu_flags;
  dbg_moves_o <= bus_active(NUM_BUSES-1 downto 0);

  -- Fetch valid & REPEAT instruction hold register
  process (clk_i)
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        if_valid_reg <= '0';
        rep_act_reg  <= '0';
        rep_inst_reg <= (others => '0');
      elsif stall_core = '0' and gcu_halted = '0' then
        if_valid_reg <= '1';
        if gcu_redirect = '1' then
          rep_act_reg <= '0';
        else
          if bundle_val = '1' and unsigned(repeat_f) /= 0 and rep_act_reg = '0' then
            rep_act_reg  <= '1';
            rep_inst_reg <= active_inst;
          elsif rep_act_reg = '1' and gcu_rep_hold = '1' then
            rep_act_reg <= '0';
          end if;
        end if;
      end if;
    end if;
  end process;

  -- ---------------------------------------------------------------------------
  -- Bundle Header & RF-Index Field Group Decode (128-bit full or 64-bit compact)
  -- ---------------------------------------------------------------------------
  gen_hdr_128 : if G_BUNDLE_W = 128 generate
    fmt_f    <= active_inst(127 downto 126);
    lane_f   <= active_inst(125 downto 124);
    repeat_f <= active_inst(123 downto 120);
    halt_f   <= active_inst(119);

    -- Split Dual-Bank RF_IDX [116:84]:
    -- RFR0 [116:111] (IND+5b), RFR1 [110:105] (IND+5b), RFR2 [104:100] (5b),
    -- RFR3 [99:95] (5b), RFW0 [94:89] (IND+5b), RFW1 [88:84] (5b)
    rfr_ind(0)  <= active_inst(116);
    rfr_addr(0) <= '0' & active_inst(115 downto 111);
    rfr_ind(1)  <= active_inst(110);
    rfr_addr(1) <= '0' & active_inst(109 downto 105);
    rfr_ind(2)  <= '0';
    rfr_addr(2) <= '1' & active_inst(104 downto 100);
    rfr_ind(3)  <= '0';
    rfr_addr(3) <= '1' & active_inst(99 downto 95);
    rfw_ind(0)  <= active_inst(94);
    rfw_addr(0) <= '0' & active_inst(93 downto 89);
    rfw_ind(1)  <= '0';
    rfw_addr(1) <= '1' & active_inst(88 downto 84);
  end generate gen_hdr_128;

  gen_hdr_64 : if G_BUNDLE_W = 64 generate
    fmt_f    <= active_inst(63 downto 62);
    lane_f   <= active_inst(61 downto 60);
    repeat_f <= active_inst(59 downto 56);
    halt_f   <= active_inst(55);

    -- Compact RF_IDX [54:40]: RFR0 [54:50], RFR1 [49:45], RFW0 [44:40] (direct r0..r31)
    rfr_ind(0)  <= '0';
    rfr_addr(0) <= '0' & active_inst(54 downto 50);
    rfr_ind(1)  <= '0';
    rfr_addr(1) <= '0' & active_inst(49 downto 45);
    rfr_ind(2)  <= '0';
    rfr_addr(2) <= (others => '0');
    rfr_ind(3)  <= '0';
    rfr_addr(3) <= (others => '0');
    rfw_ind(0)  <= '0';
    rfw_addr(0) <= '0' & active_inst(44 downto 40);
    rfw_ind(1)  <= '0';
    rfw_addr(1) <= (others => '0');
  end generate gen_hdr_64;

  -- ---------------------------------------------------------------------------
  -- Format-Multiplexed Move Slots & Immediate Decode
  -- ---------------------------------------------------------------------------
  process (active_inst, fmt_f)
    procedure clear_slots is
    begin
      for b in 0 to 7 loop
        bus_guard(b)    <= GRD_ALWAYS;
        bus_src_sock(b) <= SRC_NONE;
        bus_dst_code(b) <= 0;
      end loop;
    end procedure;
  begin
    clear_slots;
    imm_val <= (others => '0');

    if G_BUNDLE_W = 64 then
      case fmt_f is
        when "00" => -- 2-bus + IMM19
          bus_guard(0)    <= active_inst(39 downto 37);
          bus_src_sock(0) <= decode_src_sock(0, active_inst(36 downto 34));
          bus_dst_code(0) <= to_integer(unsigned(active_inst(33 downto 29)));

          bus_guard(1)    <= decode_g2(active_inst(28 downto 27));
          bus_src_sock(1) <= decode_src_sock(1, active_inst(26 downto 24));
          bus_dst_code(1) <= to_integer(unsigned(active_inst(23 downto 19)));

          imm_val <= std_logic_vector(resize(signed(active_inst(18 downto 0)), XLEN));

        when "01" => -- 4-bus compact (G2+S3+D5 per slot)
          bus_guard(0)    <= decode_g2(active_inst(39 downto 38));
          bus_src_sock(0) <= decode_src_sock(0, active_inst(37 downto 35));
          bus_dst_code(0) <= to_integer(unsigned(active_inst(34 downto 30)));

          bus_guard(1)    <= decode_g2(active_inst(29 downto 28));
          bus_src_sock(1) <= decode_src_sock(1, active_inst(27 downto 25));
          bus_dst_code(1) <= to_integer(unsigned(active_inst(24 downto 20)));

          bus_guard(2)    <= decode_g2(active_inst(19 downto 18));
          bus_src_sock(2) <= decode_src_sock(2, active_inst(17 downto 15));
          bus_dst_code(2) <= to_integer(unsigned(active_inst(14 downto 10)));

          bus_guard(3)    <= decode_g2(active_inst(9 downto 8));
          bus_src_sock(3) <= decode_src_sock(3, active_inst(7 downto 5));
          bus_dst_code(3) <= to_integer(unsigned(active_inst(4 downto 0)));

        when "10" => -- 1-bus unguarded + IMM32
          bus_guard(0)    <= GRD_ALWAYS;
          bus_src_sock(0) <= decode_src_sock(0, active_inst(39 downto 37));
          bus_dst_code(0) <= to_integer(unsigned(active_inst(36 downto 32)));
          imm_val         <= std_logic_vector(resize(signed(active_inst(31 downto 0)), XLEN));

        when others =>
          null;
      end case;
    else
      case fmt_f is
      when FMT_6BUS_IMM21 =>
        -- BUS0 [83:73] (G3+S3+D5)
        bus_guard(0)    <= active_inst(83 downto 81);
        bus_src_sock(0) <= decode_src_sock(0, active_inst(80 downto 78));
        bus_dst_code(0) <= to_integer(unsigned(active_inst(77 downto 73)));
        -- BUS1 [72:62]
        bus_guard(1)    <= active_inst(72 downto 70);
        bus_src_sock(1) <= decode_src_sock(1, active_inst(69 downto 67));
        bus_dst_code(1) <= to_integer(unsigned(active_inst(66 downto 62)));
        -- BUS2 [61:51]
        bus_guard(2)    <= active_inst(61 downto 59);
        bus_src_sock(2) <= decode_src_sock(2, active_inst(58 downto 56));
        bus_dst_code(2) <= to_integer(unsigned(active_inst(55 downto 51)));
        -- BUS3 [50:41] (G3+S3+D4)
        bus_guard(3)    <= active_inst(50 downto 48);
        bus_src_sock(3) <= decode_src_sock(3, active_inst(47 downto 45));
        bus_dst_code(3) <= to_integer(unsigned(active_inst(44 downto 41)));
        -- BUS4 [40:31]
        bus_guard(4)    <= active_inst(40 downto 38);
        bus_src_sock(4) <= decode_src_sock(4, active_inst(37 downto 35));
        bus_dst_code(4) <= to_integer(unsigned(active_inst(34 downto 31)));
        -- BUS6 [30:21]
        bus_guard(6)    <= active_inst(30 downto 28);
        bus_src_sock(6) <= decode_src_sock(6, active_inst(27 downto 25));
        bus_dst_code(6) <= to_integer(unsigned(active_inst(24 downto 21)));
        -- IMM [20:0] sign-extended
        imm_val <= std_logic_vector(resize(signed(active_inst(20 downto 0)), XLEN));

      when FMT_8BUS_FULL =>
        bus_guard(0)    <= active_inst(83 downto 81);
        bus_src_sock(0) <= decode_src_sock(0, active_inst(80 downto 78));
        bus_dst_code(0) <= to_integer(unsigned(active_inst(77 downto 73)));

        bus_guard(1)    <= active_inst(72 downto 70);
        bus_src_sock(1) <= decode_src_sock(1, active_inst(69 downto 67));
        bus_dst_code(1) <= to_integer(unsigned(active_inst(66 downto 62)));

        bus_guard(2)    <= active_inst(61 downto 59);
        bus_src_sock(2) <= decode_src_sock(2, active_inst(58 downto 56));
        bus_dst_code(2) <= to_integer(unsigned(active_inst(55 downto 51)));

        bus_guard(3)    <= active_inst(50 downto 48);
        bus_src_sock(3) <= decode_src_sock(3, active_inst(47 downto 45));
        bus_dst_code(3) <= to_integer(unsigned(active_inst(44 downto 41)));

        bus_guard(4)    <= active_inst(40 downto 38);
        bus_src_sock(4) <= decode_src_sock(4, active_inst(37 downto 35));
        bus_dst_code(4) <= to_integer(unsigned(active_inst(34 downto 31)));

        bus_guard(5)    <= active_inst(30 downto 28);
        bus_src_sock(5) <= decode_src_sock(5, active_inst(27 downto 25));
        bus_dst_code(5) <= to_integer(unsigned(active_inst(24 downto 21)));

        bus_guard(6)    <= active_inst(20 downto 18);
        bus_src_sock(6) <= decode_src_sock(6, active_inst(17 downto 15));
        bus_dst_code(6) <= to_integer(unsigned(active_inst(14 downto 11)));

        bus_guard(7)    <= active_inst(10 downto 8);
        bus_src_sock(7) <= decode_src_sock(7, active_inst(7 downto 5));
        bus_dst_code(7) <= to_integer(unsigned(active_inst(4 downto 2)));

        -- FMT = 01 inline constant LUT: 00->0, 01->1, 10->4, 11->-1
        case active_inst(1 downto 0) is
          when "00"   => imm_val <= (others => '0');
          when "01"   => imm_val <= std_logic_vector(to_unsigned(1, XLEN));
          when "10"   => imm_val <= std_logic_vector(to_unsigned(4, XLEN));
          when others => imm_val <= (others => '1');
        end case;

      when FMT_5BUS_IMM32 =>
        bus_guard(0)    <= active_inst(83 downto 81);
        bus_src_sock(0) <= decode_src_sock(0, active_inst(80 downto 78));
        bus_dst_code(0) <= to_integer(unsigned(active_inst(77 downto 73)));

        bus_guard(1)    <= active_inst(72 downto 70);
        bus_src_sock(1) <= decode_src_sock(1, active_inst(69 downto 67));
        bus_dst_code(1) <= to_integer(unsigned(active_inst(66 downto 62)));

        bus_guard(4)    <= active_inst(61 downto 59);
        bus_src_sock(4) <= decode_src_sock(4, active_inst(58 downto 56));
        bus_dst_code(4) <= to_integer(unsigned(active_inst(55 downto 52)));

        bus_guard(6)    <= active_inst(51 downto 49);
        bus_src_sock(6) <= decode_src_sock(6, active_inst(48 downto 46));
        bus_dst_code(6) <= to_integer(unsigned(active_inst(45 downto 42)));

        -- Reclaimed [41:32] for BUS5 (LSU1)
        bus_guard(5)    <= active_inst(41 downto 39);
        bus_src_sock(5) <= decode_src_sock(5, active_inst(38 downto 36));
        bus_dst_code(5) <= to_integer(unsigned(active_inst(35 downto 32)));

        imm_val <= std_logic_vector(resize(signed(active_inst(31 downto 0)), XLEN));

      when others =>
        null;
      end case;
    end if;
  end process;

  -- ---------------------------------------------------------------------------
  -- Parameterized Transport-Bus Source Muxes & Guard Evaluation
  -- ---------------------------------------------------------------------------
  gen_bus_src : for b in 0 to NUM_BUSES-1 generate
    process (bundle_val, bus_guard(b), bus_src_sock(b), bus_dst_code(b), gcu_flags,
             imm_val, rfr_data, alu_res_pad, shift_res, mul_res, lsu_rdata_pad, gcu_pc_exec, gcu_csr)
    begin
      if G_BUS_SRC_MASK(b) = '1' and G_BUS_DST_MASK(b) = '1' and
         bundle_val = '1' and bus_src_sock(b) /= SRC_NONE and bus_dst_code(b) /= 0 and
         eval_guard(bus_guard(b), gcu_flags) then
        bus_active(b) <= '1';
      else
        bus_active(b) <= '0';
      end if;

      case bus_src_sock(b) is
        when SRC_IMM        => bus_data(b) <= imm_val;
        when SRC_RFR0       => bus_data(b) <= rfr_data(0);
        when SRC_RFR1       => bus_data(b) <= rfr_data(1);
        when SRC_RFR2       => bus_data(b) <= rfr_data(2);
        when SRC_RFR3       => bus_data(b) <= rfr_data(3);
        when SRC_ALU0_RES   => bus_data(b) <= alu_res_pad(0);
        when SRC_ALU1_RES   => bus_data(b) <= alu_res_pad(1);
        when SRC_SHIFT0_RES => bus_data(b) <= shift_res;
        when SRC_MUL0_RES   => bus_data(b) <= mul_res;
        when SRC_LSU0_RDATA => bus_data(b) <= lsu_rdata_pad(0);
        when SRC_LSU1_RDATA => bus_data(b) <= lsu_rdata_pad(1);
        when SRC_GCU0_PC    => bus_data(b) <= gcu_pc_exec;
        when SRC_GCU0_CSR   => bus_data(b) <= gcu_csr;
        when SRC_B0         => bus_data(b) <= (0 => gcu_flags.b0, others => '0');
        when SRC_B1         => bus_data(b) <= (0 => gcu_flags.b1, others => '0');
        when others         => bus_data(b) <= (others => '0');
      end case;
    end process;
  end generate gen_bus_src;

  gen_bus_unused : for b in NUM_BUSES to 7 generate
    bus_active(b) <= '0';
    bus_data(b)   <= (others => '0');
  end generate gen_bus_unused;

  -- ---------------------------------------------------------------------------
  -- Destination Socket Routing (Per-Bus Local DST Maps)
  -- ---------------------------------------------------------------------------
  process (bus_active, bus_dst_code, bus_data)
  begin
    rfw_we         <= (others => '0');
    rfw_data       <= (others => (others => '0'));
    rf_ind_we      <= '0';
    rf_ind_wdata   <= (others => '0');
    b0_we          <= '0';
    b0_data        <= '0';
    b1_we          <= '0';
    b1_data        <= '0';

    alu_a_we       <= (others => '0');
    alu_a_data     <= (others => (others => '0'));
    alu_m_we       <= (others => '0');
    alu_m_data     <= (others => (others => '0'));
    alu_trig_we    <= (others => '0');
    alu_trig_op    <= (others => (others => '0'));
    alu_trig_b     <= (others => (others => '0'));

    shf_a_we       <= '0';
    shf_a_data     <= (others => '0');
    shf_c_we       <= '0';
    shf_c_data     <= (others => '0');
    shf_trig_we    <= '0';
    shf_trig_op    <= (others => '0');
    shf_trig_b     <= (others => '0');

    mul_a_we       <= '0';
    mul_a_data     <= (others => '0');
    mul_trig_we    <= '0';
    mul_trig_op    <= (others => '0');
    mul_trig_b     <= (others => '0');

    lsu_addr_we    <= (others => '0');
    lsu_addr_d     <= (others => (others => '0'));
    lsu_wdata_we   <= (others => '0');
    lsu_wdata_d    <= (others => (others => '0'));
    lsu_trig_we    <= (others => '0');
    lsu_trig_op    <= (others => (others => '0'));
    lsu_trig_off   <= (others => (others => '0'));

    gcu_a_we       <= '0';
    gcu_a_data     <= (others => '0');
    gcu_trig_we    <= '0';
    gcu_trig_op    <= (others => '0');
    gcu_trig_b     <= (others => '0');

    -- BUS0: RFW0, RF_IND, ALU0, ALU1.A, LSU0.ADDR, GCU0.A, RFW1, B0, B1
    if bus_active(0) = '1' then
      case bus_dst_code(0) is
        when 1 => rfw_we(0) <= '1'; rfw_data(0) <= bus_data(0);
        when 2 => rf_ind_we <= '1'; rf_ind_wdata <= bus_data(0);
        when 3 => alu_a_we(0) <= '1'; alu_a_data(0) <= bus_data(0);
        when 4 => alu_m_we(0) <= '1'; alu_m_data(0) <= bus_data(0);
        when 5 to 18 =>
          alu_trig_we(0) <= '1';
          alu_trig_op(0) <= std_logic_vector(to_unsigned(bus_dst_code(0) - 5, 4));
          alu_trig_b(0)  <= bus_data(0);
        when 19 => alu_a_we(1) <= '1'; alu_a_data(1) <= bus_data(0);
        when 20 => lsu_addr_we(0) <= '1'; lsu_addr_d(0) <= bus_data(0);
        when 21 => gcu_a_we <= '1'; gcu_a_data <= bus_data(0);
        when 22 => rfw_we(1) <= '1'; rfw_data(1) <= bus_data(0);
        when 23 => b0_we <= '1'; b0_data <= bus_data(0)(0);
        when 24 => b1_we <= '1'; b1_data <= bus_data(0)(0);
        when 25 =>
          alu_trig_we(0) <= '1'; alu_trig_op(0) <= ALU_OP_CMP_GTU; alu_trig_b(0) <= bus_data(0);
        when 26 =>
          alu_trig_we(0) <= '1'; alu_trig_op(0) <= ALU_OP_CMP_GTS; alu_trig_b(0) <= bus_data(0);
        when 27 =>
          if NUM_BUSES < 7 then
            gcu_trig_we <= '1'; gcu_trig_op <= GCU_OP_CSR_RD; gcu_trig_b <= bus_data(0);
          end if;
        when 28 =>
          if NUM_BUSES < 7 then
            gcu_trig_we <= '1'; gcu_trig_op <= GCU_OP_CSR_WR; gcu_trig_b <= bus_data(0);
          end if;
        when 29 =>
          if NUM_BUSES < 7 and G_PRIV_EN then
            gcu_trig_we <= '1'; gcu_trig_op <= GCU_OP_SYS; gcu_trig_b <= bus_data(0);
          end if;
        when 30 =>
          if NUM_BUSES < 5 then
            gcu_trig_we <= '1'; gcu_trig_op <= GCU_OP_JUMP; gcu_trig_b <= bus_data(0);
          end if;
        when 31 =>
          if NUM_BUSES < 5 then
            gcu_trig_we <= '1'; gcu_trig_op <= GCU_OP_CALL; gcu_trig_b <= bus_data(0);
          end if;
        when others => null;
      end case;
    end if;

    -- BUS1: RFW0, RF_IND, ALU1, ALU0.A, SHIFT0.A, LSU1.ADDR, RFW1, B0, B1
    if bus_active(1) = '1' then
      case bus_dst_code(1) is
        when 1 => rfw_we(0) <= '1'; rfw_data(0) <= bus_data(1);
        when 2 => rf_ind_we <= '1'; rf_ind_wdata <= bus_data(1);
        when 3 => alu_a_we(1) <= '1'; alu_a_data(1) <= bus_data(1);
        when 4 => alu_m_we(1) <= '1'; alu_m_data(1) <= bus_data(1);
        when 5 to 18 =>
          alu_trig_we(1) <= '1';
          alu_trig_op(1) <= std_logic_vector(to_unsigned(bus_dst_code(1) - 5, 4));
          alu_trig_b(1)  <= bus_data(1);
        when 19 => alu_a_we(0) <= '1'; alu_a_data(0) <= bus_data(1);
        when 20 => shf_a_we <= '1'; shf_a_data <= bus_data(1);
        when 21 => lsu_addr_we(1) <= '1'; lsu_addr_d(1) <= bus_data(1);
        when 22 => rfw_we(1) <= '1'; rfw_data(1) <= bus_data(1);
        when 23 => b0_we <= '1'; b0_data <= bus_data(1)(0);
        when 24 => b1_we <= '1'; b1_data <= bus_data(1)(0);
        when 25 =>
          alu_trig_we(1) <= '1'; alu_trig_op(1) <= ALU_OP_CMP_GTU; alu_trig_b(1) <= bus_data(1);
        when 26 =>
          alu_trig_we(1) <= '1'; alu_trig_op(1) <= ALU_OP_CMP_GTS; alu_trig_b(1) <= bus_data(1);
        when 27 =>
          if NUM_BUSES < 5 then
            lsu_wdata_we(0) <= '1'; lsu_wdata_d(0) <= bus_data(1);
          elsif G_ATOMIC_EN then
            lsu_trig_we(1) <= '1'; lsu_trig_op(1) <= LSU_OP_LR_W; lsu_trig_off(1) <= bus_data(1);
          end if;
        when 28 =>
          if NUM_BUSES < 5 then
            gcu_trig_we <= '1'; gcu_trig_op <= GCU_OP_TBL_BASE; gcu_trig_b <= bus_data(1);
          elsif G_ATOMIC_EN then
            lsu_trig_we(1) <= '1'; lsu_trig_op(1) <= LSU_OP_SC_W; lsu_trig_off(1) <= bus_data(1);
          end if;
        when 29 =>
          if NUM_BUSES < 5 then
            gcu_trig_we <= '1'; gcu_trig_op <= GCU_OP_TBL_JUMP; gcu_trig_b <= bus_data(1);
          elsif G_ATOMIC_EN then
            lsu_trig_we(1) <= '1'; lsu_trig_op(1) <= LSU_OP_LR_D; lsu_trig_off(1) <= bus_data(1);
          end if;
        when 30 =>
          if NUM_BUSES >= 5 and G_ATOMIC_EN then
            lsu_trig_we(1) <= '1'; lsu_trig_op(1) <= LSU_OP_SC_D; lsu_trig_off(1) <= bus_data(1);
          end if;
        when others => null;
      end case;
    end if;

    -- BUS2: RFW0, RF_IND, SHIFT0, ALU0.A, ALU1.A, RFW1, B0, B1
    if bus_active(2) = '1' then
      case bus_dst_code(2) is
        when 1 => rfw_we(0) <= '1'; rfw_data(0) <= bus_data(2);
        when 2 => rf_ind_we <= '1'; rf_ind_wdata <= bus_data(2);
        when 3 => shf_a_we <= '1'; shf_a_data <= bus_data(2);
        when 4 => shf_c_we <= '1'; shf_c_data <= bus_data(2);
        when 5 to 19 =>
          shf_trig_we <= '1';
          shf_trig_op <= std_logic_vector(to_unsigned(bus_dst_code(2) - 5, 4));
          shf_trig_b  <= bus_data(2);
        when 20 => alu_a_we(0) <= '1'; alu_a_data(0) <= bus_data(2);
        when 21 => alu_a_we(1) <= '1'; alu_a_data(1) <= bus_data(2);
        when 22 => rfw_we(1) <= '1'; rfw_data(1) <= bus_data(2);
        when 23 => b0_we <= '1'; b0_data <= bus_data(2)(0);
        when 24 => b1_we <= '1'; b1_data <= bus_data(2)(0);
        when 25 to 28 =>
          if G_ATOMIC_EN then
            lsu_trig_we(0)  <= '1';
            lsu_trig_op(0)  <= std_logic_vector(to_unsigned(bus_dst_code(2) - 15, 4));
            lsu_trig_off(0) <= bus_data(2);
          end if;
        when others => null;
      end case;
    end if;

    -- BUS3: RFW0, RF_IND, MUL0 (4..13 = MUL..REMU), RFW1
    if bus_active(3) = '1' then
      case bus_dst_code(3) is
        when 1 => rfw_we(0) <= '1'; rfw_data(0) <= bus_data(3);
        when 2 => rf_ind_we <= '1'; rf_ind_wdata <= bus_data(3);
        when 3 => mul_a_we <= '1'; mul_a_data <= bus_data(3);
        when 4 to 13 =>
          mul_trig_we <= '1';
          mul_trig_op <= std_logic_vector(to_unsigned(bus_dst_code(3) - 4, 4));
          mul_trig_b  <= bus_data(3);
        when 14 => rfw_we(1) <= '1'; rfw_data(1) <= bus_data(3);
        when 15 to 24 =>
          if NUM_BUSES < 5 then
            lsu_trig_we(0) <= '1';
            lsu_trig_op(0) <= std_logic_vector(to_unsigned(bus_dst_code(3) - 15, 4));
            lsu_trig_off(0) <= bus_data(3);
          end if;
        when 25 to 28 =>
          if NUM_BUSES < 5 and G_ATOMIC_EN then
            lsu_trig_we(0) <= '1';
            lsu_trig_op(0) <= std_logic_vector(to_unsigned(bus_dst_code(3) - 15, 4));
            lsu_trig_off(0) <= bus_data(3);
          end if;
        when others => null;
      end case;
    end if;

    -- BUS4: RFW0, LSU0, RFW1
    if bus_active(4) = '1' then
      case bus_dst_code(4) is
        when 1 => rfw_we(0) <= '1'; rfw_data(0) <= bus_data(4);
        when 2 => lsu_addr_we(0) <= '1'; lsu_addr_d(0) <= bus_data(4);
        when 3 => lsu_wdata_we(0) <= '1'; lsu_wdata_d(0) <= bus_data(4);
        when 4 to 13 =>
          lsu_trig_we(0)  <= '1';
          lsu_trig_op(0)  <= std_logic_vector(to_unsigned(bus_dst_code(4) - 4, 4));
          lsu_trig_off(0) <= bus_data(4);
        when 14 => rfw_we(1) <= '1'; rfw_data(1) <= bus_data(4);
        when others => null;
      end case;
    end if;

    -- BUS5: RFW0, LSU1, RFW1
    if bus_active(5) = '1' then
      case bus_dst_code(5) is
        when 1 => rfw_we(0) <= '1'; rfw_data(0) <= bus_data(5);
        when 2 => lsu_addr_we(1) <= '1'; lsu_addr_d(1) <= bus_data(5);
        when 3 => lsu_wdata_we(1) <= '1'; lsu_wdata_d(1) <= bus_data(5);
        when 4 to 13 =>
          lsu_trig_we(1)  <= '1';
          lsu_trig_op(1)  <= std_logic_vector(to_unsigned(bus_dst_code(5) - 4, 4));
          lsu_trig_off(1) <= bus_data(5);
        when 14 => rfw_we(1) <= '1'; rfw_data(1) <= bus_data(5);
        when others => null;
      end case;
    end if;

    -- BUS6: RFW0, RF_IND, GCU0, RFW1, B0, B1
    if bus_active(6) = '1' then
      case bus_dst_code(6) is
        when 1 => rfw_we(0) <= '1'; rfw_data(0) <= bus_data(6);
        when 2 => rf_ind_we <= '1'; rf_ind_wdata <= bus_data(6);
        when 3 => gcu_a_we <= '1'; gcu_a_data <= bus_data(6);
        when 4 to 9 =>
          gcu_trig_we <= '1';
          gcu_trig_op <= std_logic_vector(to_unsigned(bus_dst_code(6) - 4, 3));
          gcu_trig_b  <= bus_data(6);
        when 10 => rfw_we(1) <= '1'; rfw_data(1) <= bus_data(6);
        when 11 => b0_we <= '1'; b0_data <= bus_data(6)(0);
        when 12 => b1_we <= '1'; b1_data <= bus_data(6)(0);
        when 13 =>
          if G_PRIV_EN then
            gcu_trig_we <= '1';
            gcu_trig_op <= GCU_OP_SYS;
            gcu_trig_b  <= bus_data(6);
          end if;
        when others => null;
      end case;
    end if;

    -- BUS7: RFW0, RF_IND, ALU0.A, ALU1.A, SHIFT0.A, MUL0.A, LSU0.WDATA
    if bus_active(7) = '1' then
      case bus_dst_code(7) is
        when 1 => rfw_we(0) <= '1'; rfw_data(0) <= bus_data(7);
        when 2 => rf_ind_we <= '1'; rf_ind_wdata <= bus_data(7);
        when 3 => alu_a_we(0) <= '1'; alu_a_data(0) <= bus_data(7);
        when 4 => alu_a_we(1) <= '1'; alu_a_data(1) <= bus_data(7);
        when 5 => shf_a_we <= '1'; shf_a_data <= bus_data(7);
        when 6 => mul_a_we <= '1'; mul_a_data <= bus_data(7);
        when 7 => lsu_wdata_we(0) <= '1'; lsu_wdata_d(0) <= bus_data(7);
        when others => null;
      end case;
    end if;
  end process;

  -- ---------------------------------------------------------------------------
  -- Submodule Instantiations (Zero Hardware when Disabled via Generate)
  -- ---------------------------------------------------------------------------
  rfw_we_eff  <= rfw_we when (not G_PRIV_EN or gcu_trap_sq = '0') else (others => '0');
  lsu_twe_eff <= lsu_trig_we(0 to N_LSU-1) when (not G_PRIV_EN or gcu_trap_sq = '0') else (others => '0');

  u_rf : entity work.rf_shared
    generic map (
      G_INDIRECT_EN => G_RF_INDIRECT_EN
    )
    port map (
      clk_i       => clk_i,
      rst_i       => rst_i,
      ind_we_i    => rf_ind_we,
      ind_wdata_i => rf_ind_wdata,
      sink_en_i   => gcu_sink_en,
      sink_idx_i  => gcu_sink_idx,
      raddr_i     => rfr_addr,
      rind_i      => rfr_ind,
      rdata_o     => rfr_data,
      we_i        => rfw_we_eff,
      waddr_i     => rfw_addr,
      wind_i      => rfw_ind,
      wdata_i     => rfw_data,
      eff_waddr_o => rfw_eff_addr
    );

  gen_alu : for i in 0 to N_ALU_SWAR-1 generate
    u_alu : entity work.fu_alu_swar
      generic map (
        G_SWAR_NIBBLE_EN => G_SWAR_NIBBLE_EN,
        G_ALU_LATENCY    => G_ALU_LATENCY
      )
      port map (
        clk_i      => clk_i,
        rst_i      => rst_i,
        stall_i    => stall_core,
        a_we_i     => alu_a_we(i),
        a_data_i   => alu_a_data(i),
        m_we_i     => alu_m_we(i),
        m_data_i   => alu_m_data(i),
        trig_we_i  => alu_trig_we(i),
        trig_op_i  => alu_trig_op(i),
        trig_b_i   => alu_trig_b(i),
        lane_i     => lane_f,
        res_o      => alu_res(i),
        flags_we_o => alu_fwe(i),
        flag_z_o   => alu_fz(i),
        flag_c_o   => alu_fc(i),
        flag_any_o => alu_fany(i),
        flag_all_o => alu_fall(i)
      );
  end generate gen_alu;

  -- Live Hart 1 IFETCH1 + Split-Mode 64-bit compact decode (G_SMT_EN = true)
  imem1_addr_o <= smt_h1_pc when G_SMT_EN else (others => '0');
  imem1_req_o  <= '1' when (G_SMT_EN and rst_i = '0' and smt_split_act = '1' and
                            smt_h1_halted = '0' and imem1_rdy_i = '1') else '0';
  h1_stall_s   <= (not imem1_rdy_i) or smt_mul_stl1 or smt_shf_stl1 or smt_bar_stall when G_SMT_EN else '1';

  gen_smt_if1 : if G_SMT_EN generate
    p_h1_val : process (clk_i)
    begin
      if rising_edge(clk_i) then
        if rst_i = '1' or smt_split_act = '0' then
          h1_if_val_r <= '0';
        elsif h1_stall_s = '0' then
          h1_if_val_r <= not smt_h1_halted;
        end if;
      end if;
    end process p_h1_val;

    -- Decode Hart 1 64-bit compact bundle from imem1_rdata_i directly onto GCU1 + shared FU requests
    h1_fmt_s     <= imem1_rdata_i(63 downto 62);
    h1_rep_s     <= imem1_rdata_i(59 downto 56);
    h1_halt_s    <= imem1_rdata_i(55) when (h1_if_val_r = '1' and smt_split_act = '1') else '0';
    h1_a_we_s    <= '1' when (smt_split_act = '1' and h1_if_val_r = '1' and
                              ((imem1_rdata_i(33 downto 29) = "10101") or (bus_active(6) = '1' and bus_dst_code(6) = 3))) else '0';
    h1_a_data_s  <= std_logic_vector(resize(signed(imem1_rdata_i(18 downto 0)), XLEN))
                    when (h1_fmt_s = "00" and imem1_rdata_i(33 downto 29) = "10101") else
                    std_logic_vector(resize(signed(imem1_rdata_i(31 downto 0)), XLEN))
                    when (h1_fmt_s = "10" and imem1_rdata_i(36 downto 32) = "10101") else
                    bus_data(6);
    h1_trig_we_s <= '1' when (smt_split_act = '1' and h1_if_val_r = '1' and
                              ((imem1_rdata_i(33 downto 29) >= "11011") or
                               (bus_active(6) = '1' and ((bus_dst_code(6) >= 4 and bus_dst_code(6) <= 9) or bus_dst_code(6) = 13)))) else '0';
    h1_trig_op_s <= GCU_OP_JUMP when (imem1_rdata_i(33 downto 29) = "11110") else
                    GCU_OP_CALL when (imem1_rdata_i(33 downto 29) = "11111") else
                    GCU_OP_CSR_RD when (imem1_rdata_i(33 downto 29) = "11011") else
                    GCU_OP_CSR_WR when (imem1_rdata_i(33 downto 29) = "11100") else
                    GCU_OP_SYS when (imem1_rdata_i(33 downto 29) = "11101" or bus_dst_code(6) = 13) else
                    std_logic_vector(to_unsigned(bus_dst_code(6) - 4, 3)) when (bus_dst_code(6) >= 4 and bus_dst_code(6) <= 9) else
                    (others => '0');
    h1_trig_b_s  <= std_logic_vector(resize(signed(imem1_rdata_i(18 downto 0)), XLEN))
                    when (h1_fmt_s = "00" and imem1_rdata_i(33 downto 29) >= "11011") else
                    std_logic_vector(resize(signed(imem1_rdata_i(31 downto 0)), XLEN))
                    when (h1_fmt_s = "10" and imem1_rdata_i(36 downto 32) >= "11011") else
                    bus_data(6);
    h1_mul_req_s <= '1' when (smt_split_act = '1' and h1_if_val_r = '1' and
                              ((imem1_rdata_i(23 downto 19) = "00110") or (bus_active(7) = '1' and bus_dst_code(7) = 6))) else '0';
    h1_shf_req_s <= '1' when (smt_split_act = '1' and h1_if_val_r = '1' and
                              ((imem1_rdata_i(23 downto 19) = "00101") or (bus_active(7) = '1' and bus_dst_code(7) = 5))) else '0';
  end generate gen_smt_if1;

  shf_twe_eff  <= (smt_shf_gnt0 or smt_shf_gnt1) when G_SMT_EN else shf_trig_we;
  mul_twe_eff  <= (smt_mul_gnt0 or smt_mul_gnt1) when G_SMT_EN else mul_trig_we;

  gen_shift : if N_SHIFT_PERM > 0 generate
    u_shift : entity work.fu_shift_perm
      port map (
        clk_i     => clk_i,
        rst_i     => rst_i,
        stall_i   => stall_core,
        a_we_i    => shf_a_we,
        a_data_i  => shf_a_data,
        c_we_i    => shf_c_we,
        c_data_i  => shf_c_data,
        trig_we_i => shf_twe_eff,
        trig_op_i => shf_trig_op,
        trig_b_i  => shf_trig_b,
        lane_i    => lane_f,
        res_o     => shift_res
      );
  end generate gen_shift;

  gen_mul : if N_MUL_DIV > 0 generate
    u_mul : entity work.fu_mul_div
      generic map (
        G_DIV_EN => G_FU_DIV_EN
      )
      port map (
        clk_i     => clk_i,
        rst_i     => rst_i,
        stall_i   => stall_core,
        a_we_i    => mul_a_we,
        a_data_i  => mul_a_data,
        trig_we_i => mul_twe_eff,
        trig_op_i => mul_trig_op,
        trig_b_i  => mul_trig_b,
        res_o     => mul_res
      );
  end generate gen_mul;

  gen_lsu0 : if N_LSU > 0 generate
    u_lsu0 : entity work.fu_lsu
      generic map (
        G_ATOMIC_EN => G_ATOMIC_EN
      )
      port map (
        clk_i        => clk_i,
        rst_i        => rst_i,
        stall_i      => stall_core,
        resv_clear_i => lsu_resv_clr,
        addr_we_i    => lsu_addr_we(0),
        addr_i       => lsu_addr_d(0),
        wdata_we_i   => lsu_wdata_we(0),
        wdata_i      => lsu_wdata_d(0),
        trig_we_i    => lsu_twe_eff(0),
        trig_op_i    => lsu_trig_op(0),
        trig_off_i   => lsu_trig_off(0),
        rdata_o      => lsu_rdata(0),
        dmem_req_o   => lsu0_dmem_req,
        dmem_rsp_i   => dmem_rsp_i(0),
        stall_o      => lsu_stall(0),
        err_o        => lsu_err(0)
      );
  end generate gen_lsu0;

  gen_lsu : for i in 1 to N_LSU-1 generate
    u_lsu : entity work.fu_lsu
      generic map (
        G_ATOMIC_EN => G_ATOMIC_EN
      )
      port map (
        clk_i        => clk_i,
        rst_i        => rst_i,
        stall_i      => stall_core,
        resv_clear_i => lsu_resv_clr,
        addr_we_i    => lsu_addr_we(i),
        addr_i       => lsu_addr_d(i),
        wdata_we_i   => lsu_wdata_we(i),
        wdata_i      => lsu_wdata_d(i),
        trig_we_i    => lsu_twe_eff(i),
        trig_op_i    => lsu_trig_op(i),
        trig_off_i   => lsu_trig_off(i),
        rdata_o      => lsu_rdata(i),
        dmem_req_o   => dmem_req_o(i),
        dmem_rsp_i   => dmem_rsp_i(i),
        stall_o      => lsu_stall(i),
        err_o        => lsu_err(i)
      );
  end generate gen_lsu;

  -- Async-IRQ drain hold-off: defer external/timer IRQs while any multi-cycle
  -- FU trigger has an in-flight pipeline stage (never drops pending IRQs).
  fu_busy_s <= '1' when (
      (or alu_trig_we) = '1' or shf_twe_eff = '1' or mul_twe_eff = '1' or
      (or lsu_twe_eff) = '1' or fu_pipe_busy_r /= "00"
    ) else '0';

  process (clk_i)
    variable v_any_trig : std_logic;
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        fu_pipe_busy_r <= "00";
      elsif stall_core = '0' then
        if (or lsu_twe_eff) = '1' or mul_twe_eff = '1' or
           (G_ALU_LATENCY = 2 and (or alu_trig_we) = '1') or
           shf_twe_eff = '1' then
          v_any_trig := '1';
        else
          v_any_trig := '0';
        end if;
        fu_pipe_busy_r(0) <= v_any_trig;
        fu_pipe_busy_r(1) <= fu_pipe_busy_r(0) and (or lsu_twe_eff or mul_twe_eff);
      end if;
    end if;
  end process;

  gen_gcu : if N_GCU > 0 generate
    u_gcu : entity work.fu_gcu
      generic map (
        G_DIV_EN         => G_FU_DIV_EN,
        G_RF_INDIRECT_EN => G_RF_INDIRECT_EN,
        G_SWAR_NIBBLE_EN => G_SWAR_NIBBLE_EN,
        G_ALU_LATENCY    => G_ALU_LATENCY,
        G_BUNDLE_W       => G_BUNDLE_W,
        G_TLB_ENTRIES    => G_TLB_ENTRIES,
        G_PRIV_EN        => G_PRIV_EN,
        G_MMU_EN         => G_MMU_EN,
        G_CACHE_EN       => G_CACHE_EN,
        G_ICACHE_KB      => G_ICACHE_KB,
        G_DCACHE_KB      => G_DCACHE_KB,
        G_ATOMIC_EN      => G_ATOMIC_EN,
        G_BP_EN          => G_BP_EN,
        G_BTB_ENTRIES    => G_BTB_ENTRIES,
        G_SMT_EN         => G_SMT_EN,
        G_HART_ID        => 0
      )
      port map (
        clk_i             => clk_i,
        rst_i             => rst_i,
        stall_i           => stall_core,
        a_we_i            => gcu_a_we,
        a_data_i          => gcu_a_data,
        trig_we_i         => gcu_trig_we,
        trig_op_i         => gcu_trig_op,
        trig_b_i          => gcu_trig_b,
        bundle_val_i      => bundle_val,
        repeat_i          => repeat_f,
        halt_i            => halt_f,
        alu_fwe_i         => alu_fwe,
        alu_fz_i          => alu_fz,
        alu_fc_i          => alu_fc,
        alu_fany_i        => alu_fany,
        alu_fall_i        => alu_fall,
        b0_we_i           => b0_we,
        b0_data_i         => b0_data,
        b1_we_i           => b1_we,
        b1_data_i         => b1_data,
        lsu_wcoll_i       => lsu_wcoll_i,
        mem_err_i         => any_mem_err,
        event_i           => event_i,
        irq_timer_i       => irq_timer_i,
        irq_ext_i         => irq_ext_i,
        fu_busy_i         => fu_busy_s,
        imem_fault_i      => eff_ifault,
        imem_fault_addr_i => eff_ifaddr,
        dmem_fault_i      => eff_dfault,
        dmem_fault_we_i   => mmu_dfwe,
        dmem_fault_addr_i => eff_dfaddr,
        flags_o           => gcu_flags,
        pc_fetch_o        => gcu_pc_fetch,
        pc_exec_o         => gcu_pc_exec,
        csr_rdata_o       => gcu_csr,
        redirect_o        => gcu_redirect,
        rep_hold_o        => gcu_rep_hold,
        halted_o          => gcu_halted,
        rf_sink_en_o      => gcu_sink_en,
        rf_sink_idx_o     => gcu_sink_idx,
        trap_squash_o     => gcu_trap_sq,
        priv_mode_o       => gcu_priv_mode,
        satp_o            => gcu_satp,
        mstatus_sum_o     => gcu_sum,
        mstatus_mxr_o     => gcu_mxr,
        sfence_o          => gcu_sfence,
        fence_i_o         => gcu_fence_i,
        smt_mode_o        => gcu_smt_mode,
        hart1_pc_o        => gcu_hart1_pc,
        smt_mode_req_o    => gcu_smt_req,
        smt_mode_we_o     => gcu_smt_we
      );
  end generate gen_gcu;

  -- v1+ Exception/Commit-Squash Hook:
  -- Option C Split/Merge TTA-SMT controller (0 LUTs / FFs when G_SMT_EN = false)
  u_smt : entity work.smt_ctrl
    generic map (
      G_SMT_EN         => G_SMT_EN,
      G_DIV_EN         => G_FU_DIV_EN,
      G_RF_INDIRECT_EN => G_RF_INDIRECT_EN,
      G_SWAR_NIBBLE_EN => G_SWAR_NIBBLE_EN,
      G_ALU_LATENCY    => G_ALU_LATENCY
    )
    port map (
      clk_i           => clk_i,
      rst_i           => rst_i,
      mode_we_i       => gcu_smt_we,
      mode_req_i      => gcu_smt_req,
      hart1_boot_pc_i => gcu_hart1_pc,
      lsu0_busy_i     => lsu_stall(0),
      lsu1_busy_i     => lsu_stall(N_LSU - 1),
      h1_stall_i      => h1_stall_s,
      h1_bundle_val_i => h1_if_val_r and smt_split_act,
      h1_repeat_i     => h1_rep_s,
      h1_halt_i       => h1_halt_s,
      h1_a_we_i       => h1_a_we_s,
      h1_a_data_i     => h1_a_data_s,
      h1_trig_we_i    => h1_trig_we_s,
      h1_trig_op_i    => h1_trig_op_s,
      h1_trig_b_i     => h1_trig_b_s,
      h1_alu1_fwe_i   => alu_fwe(N_ALU_SWAR - 1),
      h1_alu1_fz_i    => alu_fz(N_ALU_SWAR - 1),
      h1_alu1_fc_i    => alu_fc(N_ALU_SWAR - 1),
      h1_alu1_fany_i  => alu_fany(N_ALU_SWAR - 1),
      h1_alu1_fall_i  => alu_fall(N_ALU_SWAR - 1),
      h1_b1_we_i      => b1_we and smt_split_act,
      h1_b1_data_i    => b1_data,
      mul_req0_i      => mul_trig_we,
      mul_req1_i      => h1_mul_req_s,
      shf_req0_i      => shf_trig_we,
      shf_req1_i      => h1_shf_req_s,
      split_active_o  => smt_split_act,
      barrier_stall_o => smt_bar_stall,
      hart1_parked_o  => smt_h1_parked,
      hart1_pc_o      => smt_h1_pc,
      hart1_halted_o  => smt_h1_halted,
      hart1_flags_o   => smt_h1_flags,
      hart1_csr_o     => smt_h1_csr,
      mul_gnt0_o      => smt_mul_gnt0,
      mul_gnt1_o      => smt_mul_gnt1,
      mul_stall0_o    => smt_mul_stl0,
      mul_stall1_o    => smt_mul_stl1,
      shf_gnt0_o      => smt_shf_gnt0,
      shf_gnt1_o      => smt_shf_gnt1,
      shf_stall0_o    => smt_shf_stl0,
      shf_stall1_o    => smt_shf_stl1
    );

  -- Future v1+ MMU/page-fault support will insert a 1-cycle commit/squash gate
  -- on rfw_we and dmem_req_o.we when any_mem_err = '1' and expose FU registers
  -- via GCU CSR context window (0x40..0x5F).

end architecture rtl;
