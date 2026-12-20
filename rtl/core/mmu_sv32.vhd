-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.6 - Parameterized Sv32 MMU & Fully-Associative TLB
-- 100% Vendor-Independent VHDL-2008
-- Active only when G_MMU_EN = true, satp.MODE = 1, and priv_mode /= M-mode.
--
-- Timing-hardened 2-tier TLB:
--   - PTW_IDLE checks only 1-entry registered L0 micro-TLBs (last_itlb_reg /
--     last_dtlb_reg) keeping the critical path out of fu_gcu/stall_core.
--   - Permission faults are ALWAYS registered through PTW_FAULT (never
--     driven combinationally from TLB state into fu_gcu trap squash).
--   - L0 misses transition to PTW_LOOKUP (1-cycle isolated CAM scan over the
--     G_TLB_ENTRIES-entry L1 TLB) before starting a hardware PTW walk.
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity mmu_sv32 is
  generic (
    G_TLB_ENTRIES : integer := 16
  );
  port (
    clk_i              : in  std_logic;
    rst_i              : in  std_logic;
    -- CSR / Privilege controls
    satp_i             : in  xlen_t;
    priv_mode_i        : in  std_logic_vector(1 downto 0);
    mstatus_sum_i      : in  std_logic;
    mstatus_mxr_i      : in  std_logic;
    sfence_i           : in  std_logic;
    -- External stall handshake (ensures PTW reads latch cleanly under backpressure)
    mem_rdy_i          : in  std_logic;
    -- Virtual requests from core
    core_imem_req_i    : in  imem_req_t;
    core_dmem0_req_i   : in  dmem_req_t;
    -- Physical DMEM port 0 response (shared for PTW walks)
    dmem0_rsp_i        : in  dmem_rsp_t;
    -- Physical requests out to memories
    phys_imem_req_o    : out imem_req_t;
    phys_dmem0_req_o   : out dmem_req_t;
    -- Pipeline stall & precise fault outputs
    mmu_stall_o        : out std_logic;
    imem_fault_o       : out std_logic;
    imem_fault_addr_o  : out xlen_t;
    dmem_fault_o       : out std_logic;
    dmem_fault_we_o    : out std_logic;
    dmem_fault_addr_o  : out xlen_t
  );
end entity mmu_sv32;

architecture rtl of mmu_sv32 is
  type tlb_entry_t is record
    valid   : std_logic;
    is_mega : std_logic;
    glob    : std_logic;
    asid    : std_logic_vector(8 downto 0);
    vpn     : std_logic_vector(19 downto 0);
    ppn     : std_logic_vector(21 downto 0);
    perm    : std_logic_vector(7 downto 0); -- [7:0] = D,A,G,U,X,W,R,V
  end record tlb_entry_t;

  constant TLB_ZERO : tlb_entry_t := (
    valid   => '0',
    is_mega => '0',
    glob    => '0',
    asid    => (others => '0'),
    vpn     => (others => '0'),
    ppn     => (others => '0'),
    perm    => (others => '0')
  );

  type tlb_arr_t is array (0 to G_TLB_ENTRIES - 1) of tlb_entry_t;
  type ptw_state_t is (
    PTW_IDLE, PTW_LOOKUP, PTW_L1_REQ, PTW_L1_WAIT, PTW_L0_REQ, PTW_L0_WAIT, PTW_FAULT
  );

  signal tlb_reg       : tlb_arr_t := (others => TLB_ZERO);
  signal last_itlb_reg : tlb_entry_t := TLB_ZERO;
  signal last_dtlb_reg : tlb_entry_t := TLB_ZERO;
  -- Pre-decoded L0 permission bits + context tag (removes check_perm from PTW_IDLE -> mmu_stall_o)
  signal l0_i_ctx_reg  : std_logic_vector(1 downto 0) := (others => '0');
  signal l0_i_ex_ok_r  : std_logic := '0';
  signal l0_d_ctx_reg  : std_logic_vector(3 downto 0) := (others => '0');
  signal l0_d_rd_ok_r  : std_logic := '0';
  signal l0_d_wr_ok_r  : std_logic := '0';
  signal repl_idx_reg  : natural range 0 to G_TLB_ENTRIES - 1 := 0;
  signal state_reg     : ptw_state_t := PTW_IDLE;
  signal walk_va_reg   : std_logic_vector(31 downto 0) := (others => '0');
  signal walk_fetch_r  : std_logic := '0';
  signal walk_store_r  : std_logic := '0';
  signal pte_addr_reg  : std_logic_vector(31 downto 0) := (others => '0');

  function entry_match(
    e    : tlb_entry_t;
    asid : std_logic_vector(8 downto 0);
    va   : std_logic_vector(31 downto 0)
  ) return boolean is
  begin
    if e.valid = '1' and (e.glob = '1' or e.asid = asid) then
      if e.is_mega = '1' then
        return (e.vpn(19 downto 10) = va(31 downto 22));
      else
        return (e.vpn = va(31 downto 12));
      end if;
    end if;
    return false;
  end function;

  function entry_pa(
    e  : tlb_entry_t;
    va : std_logic_vector(31 downto 0)
  ) return std_logic_vector is
  begin
    if e.is_mega = '1' then
      return e.ppn(19 downto 10) & va(21 downto 0);
    else
      return e.ppn(19 downto 0) & va(11 downto 0);
    end if;
  end function;

  function check_perm(
    perm     : std_logic_vector(7 downto 0);
    priv     : std_logic_vector(1 downto 0);
    sum_bit  : std_logic;
    mxr_bit  : std_logic;
    is_fetch : std_logic;
    is_store : std_logic
  ) return boolean is
    variable v_r, v_w, v_x, v_u, v_a, v_d : std_logic;
  begin
    v_r := perm(1);
    v_w := perm(2);
    v_x := perm(3);
    v_u := perm(4);
    v_a := perm(6);
    v_d := perm(7);
    if priv = PRIV_U and v_u = '0' then
      return false;
    end if;
    if priv = PRIV_S and v_u = '1' and sum_bit = '0' then
      return false;
    end if;
    if v_a = '0' then
      return false;
    end if;
    if is_fetch = '1' then
      return v_x = '1';
    elsif is_store = '1' then
      return (v_w = '1') and (v_d = '1');
    else
      return (v_r = '1') or (mxr_bit = '1' and v_x = '1');
    end if;
  end function;

begin

  -- Combinational fast-path using ONLY 1-entry L0 micro-TLBs; faults strictly from PTW_FAULT
  p_comb : process (all)
    variable v_xlate : boolean;
    variable v_asid  : std_logic_vector(8 downto 0);
    variable v_va_i  : std_logic_vector(31 downto 0);
    variable v_va_d  : std_logic_vector(31 downto 0);
    variable v_ihit  : boolean;
    variable v_dhit  : boolean;
    variable v_iok   : boolean;
    variable v_dok   : boolean;
  begin
    phys_imem_req_o   <= core_imem_req_i;
    phys_dmem0_req_o  <= core_dmem0_req_i;
    mmu_stall_o       <= '0';
    imem_fault_o      <= '0';
    imem_fault_addr_o <= (others => '0');
    dmem_fault_o      <= '0';
    dmem_fault_we_o   <= '0';
    dmem_fault_addr_o <= (others => '0');

    v_xlate := (satp_i(31) = '1') and (priv_mode_i /= PRIV_M);
    v_asid  := satp_i(30 downto 22);
    v_va_i  := std_logic_vector(resize(unsigned(core_imem_req_i.addr), 32));
    v_va_d  := std_logic_vector(resize(unsigned(core_dmem0_req_i.addr), 32));

    v_dhit := v_xlate and entry_match(last_dtlb_reg, v_asid, v_va_d) and
              (l0_d_ctx_reg = (priv_mode_i & mstatus_sum_i & mstatus_mxr_i));
    if core_dmem0_req_i.we = '1' then
      v_dok := v_dhit and (l0_d_wr_ok_r = '1');
    else
      v_dok := v_dhit and (l0_d_rd_ok_r = '1');
    end if;
    v_ihit := v_xlate and entry_match(last_itlb_reg, v_asid, v_va_i) and
              (l0_i_ctx_reg = priv_mode_i);
    v_iok  := v_ihit and (l0_i_ex_ok_r = '1');

    case state_reg is
      when PTW_IDLE =>
        if v_xlate then
          -- Data translation (1-entry L0 fast path; miss or perm fail stalls 1 cycle)
          if core_dmem0_req_i.en = '1' then
            if v_dhit and v_dok then
              phys_dmem0_req_o.addr <= std_logic_vector(resize(unsigned(entry_pa(last_dtlb_reg, v_va_d)), XLEN));
            else
              mmu_stall_o         <= '1';
              phys_dmem0_req_o.en <= '0';
              phys_dmem0_req_o.we <= '0';
              phys_imem_req_o.en  <= '0';
            end if;
          end if;
          -- Instruction translation (when DMEM did not stall)
          if core_imem_req_i.en = '1' and not (core_dmem0_req_i.en = '1' and not (v_dhit and v_dok)) then
            if v_ihit and v_iok then
              phys_imem_req_o.addr <= std_logic_vector(resize(unsigned(entry_pa(last_itlb_reg, v_va_i)), XLEN));
            else
              mmu_stall_o         <= '1';
              phys_dmem0_req_o.en <= '0';
              phys_dmem0_req_o.we <= '0';
              phys_imem_req_o.en  <= '0';
            end if;
          end if;
        end if;

      when PTW_LOOKUP =>
        mmu_stall_o         <= '1';
        phys_imem_req_o.en  <= '0';
        phys_dmem0_req_o.en <= '0';
        phys_dmem0_req_o.we <= '0';

      when PTW_L1_REQ | PTW_L0_REQ =>
        mmu_stall_o            <= '1';
        phys_imem_req_o.en     <= '0';
        phys_dmem0_req_o.en    <= '1';
        phys_dmem0_req_o.we    <= '0';
        phys_dmem0_req_o.wstrb <= (others => '0');
        phys_dmem0_req_o.addr  <= std_logic_vector(resize(unsigned(pte_addr_reg), XLEN));

      when PTW_L1_WAIT | PTW_L0_WAIT =>
        mmu_stall_o         <= '1';
        phys_imem_req_o.en  <= '0';
        phys_dmem0_req_o.en <= '0';
        phys_dmem0_req_o.we <= '0';

      when PTW_FAULT =>
        -- Strictly registered fault signals (0 combinational CAM levels into fu_gcu)
        mmu_stall_o         <= '0';
        phys_imem_req_o.en  <= '0';
        phys_dmem0_req_o.en <= '0';
        phys_dmem0_req_o.we <= '0';
        if walk_fetch_r = '1' then
          imem_fault_o      <= '1';
          imem_fault_addr_o <= std_logic_vector(resize(unsigned(walk_va_reg), XLEN));
        else
          dmem_fault_o      <= '1';
          dmem_fault_we_o   <= walk_store_r;
          dmem_fault_addr_o <= std_logic_vector(resize(unsigned(walk_va_reg), XLEN));
        end if;
    end case;
  end process p_comb;

  -- Sequential PTW FSM, isolated 16-entry CAM scan (PTW_LOOKUP), and L0/L1 TLB fill
  p_seq : process (clk_i)
    variable v_xlate    : boolean;
    variable v_asid     : std_logic_vector(8 downto 0);
    variable v_root_ppn : unsigned(21 downto 0);
    variable v_va_i     : std_logic_vector(31 downto 0);
    variable v_va_d     : std_logic_vector(31 downto 0);
    variable v_ihit     : boolean;
    variable v_dhit     : boolean;
    variable v_iok      : boolean;
    variable v_dok      : boolean;
    variable v_hit      : boolean;
    variable v_entry    : tlb_entry_t;
    variable v_pte      : std_logic_vector(31 downto 0);
    variable v_pte_ppn  : unsigned(21 downto 0);
    variable v_next_pa  : unsigned(33 downto 0);
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        tlb_reg       <= (others => TLB_ZERO);
        last_itlb_reg <= TLB_ZERO;
        last_dtlb_reg <= TLB_ZERO;
        l0_i_ctx_reg  <= (others => '0');
        l0_i_ex_ok_r  <= '0';
        l0_d_ctx_reg  <= (others => '0');
        l0_d_rd_ok_r  <= '0';
        l0_d_wr_ok_r  <= '0';
        repl_idx_reg  <= 0;
        state_reg     <= PTW_IDLE;
        walk_va_reg   <= (others => '0');
        walk_fetch_r  <= '0';
        walk_store_r  <= '0';
        pte_addr_reg  <= (others => '0');
      elsif sfence_i = '1' then
        tlb_reg       <= (others => TLB_ZERO);
        last_itlb_reg <= TLB_ZERO;
        last_dtlb_reg <= TLB_ZERO;
        l0_i_ctx_reg  <= (others => '0');
        l0_i_ex_ok_r  <= '0';
        l0_d_ctx_reg  <= (others => '0');
        l0_d_rd_ok_r  <= '0';
        l0_d_wr_ok_r  <= '0';
        repl_idx_reg  <= 0;
        state_reg     <= PTW_IDLE;
      else
        v_xlate    := (satp_i(31) = '1') and (priv_mode_i /= PRIV_M);
        v_asid     := satp_i(30 downto 22);
        v_root_ppn := unsigned(satp_i(21 downto 0));
        v_va_i     := std_logic_vector(resize(unsigned(core_imem_req_i.addr), 32));
        v_va_d     := std_logic_vector(resize(unsigned(core_dmem0_req_i.addr), 32));

        case state_reg is
          when PTW_IDLE =>
            if v_xlate then
              v_dhit := entry_match(last_dtlb_reg, v_asid, v_va_d) and
                        (l0_d_ctx_reg = (priv_mode_i & mstatus_sum_i & mstatus_mxr_i));
              if core_dmem0_req_i.we = '1' then
                v_dok := v_dhit and (l0_d_wr_ok_r = '1');
              else
                v_dok := v_dhit and (l0_d_rd_ok_r = '1');
              end if;
              v_ihit := entry_match(last_itlb_reg, v_asid, v_va_i) and
                        (l0_i_ctx_reg = priv_mode_i);
              v_iok  := v_ihit and (l0_i_ex_ok_r = '1');

              if core_dmem0_req_i.en = '1' and not v_dok then
                walk_va_reg  <= v_va_d;
                walk_fetch_r <= '0';
                walk_store_r <= core_dmem0_req_i.we;
                if v_dhit then
                  state_reg <= PTW_FAULT;
                else
                  state_reg <= PTW_LOOKUP;
                end if;
              elsif core_imem_req_i.en = '1' and not v_iok then
                walk_va_reg  <= v_va_i;
                walk_fetch_r <= '1';
                walk_store_r <= '0';
                if v_ihit then
                  state_reg <= PTW_FAULT;
                else
                  state_reg <= PTW_LOOKUP;
                end if;
              end if;
            end if;

          when PTW_LOOKUP =>
            v_hit   := false;
            v_entry := TLB_ZERO;
            for i in 0 to G_TLB_ENTRIES - 1 loop
              if (not v_hit) and entry_match(tlb_reg(i), v_asid, walk_va_reg) then
                v_hit   := true;
                v_entry := tlb_reg(i);
              end if;
            end loop;

            if v_hit then
              if walk_fetch_r = '1' then
                last_itlb_reg <= v_entry;
                l0_i_ctx_reg  <= priv_mode_i;
                if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '1', '0') then
                  l0_i_ex_ok_r <= '1';
                else
                  l0_i_ex_ok_r <= '0';
                end if;
              else
                last_dtlb_reg <= v_entry;
                l0_d_ctx_reg  <= priv_mode_i & mstatus_sum_i & mstatus_mxr_i;
                if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '0') then
                  l0_d_rd_ok_r <= '1';
                else
                  l0_d_rd_ok_r <= '0';
                end if;
                if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '1') then
                  l0_d_wr_ok_r <= '1';
                else
                  l0_d_wr_ok_r <= '0';
                end if;
              end if;
              if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, walk_fetch_r, walk_store_r) then
                state_reg <= PTW_IDLE;
              else
                state_reg <= PTW_FAULT;
              end if;
            else
              v_next_pa    := (v_root_ppn & to_unsigned(0, 12)) + resize(unsigned(walk_va_reg(31 downto 22)) & "00", 34);
              pte_addr_reg <= std_logic_vector(v_next_pa(31 downto 0));
              state_reg    <= PTW_L1_REQ;
            end if;

          when PTW_L1_REQ =>
            if mem_rdy_i = '1' then
              state_reg <= PTW_L1_WAIT;
            end if;

          when PTW_L1_WAIT =>
            v_pte := std_logic_vector(resize(unsigned(dmem0_rsp_i.rdata), 32));
            if v_pte(0) = '0' or (v_pte(1) = '0' and v_pte(2) = '1') then
              state_reg <= PTW_FAULT;
            elsif v_pte(1) = '1' or v_pte(3) = '1' then
              -- 4 MiB megapage leaf (must have PPN[9:0] == 0)
              if unsigned(v_pte(19 downto 10)) /= 0 then
                state_reg <= PTW_FAULT;
              else
                v_entry.valid   := '1';
                v_entry.is_mega := '1';
                v_entry.glob    := v_pte(5);
                v_entry.asid    := v_asid;
                v_entry.vpn     := walk_va_reg(31 downto 12);
                v_entry.ppn     := v_pte(31 downto 10);
                v_entry.perm    := v_pte(7 downto 0);
                tlb_reg(repl_idx_reg) <= v_entry;
                if walk_fetch_r = '1' then
                  last_itlb_reg <= v_entry;
                  l0_i_ctx_reg  <= priv_mode_i;
                  if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '1', '0') then
                    l0_i_ex_ok_r <= '1';
                  else
                    l0_i_ex_ok_r <= '0';
                  end if;
                else
                  last_dtlb_reg <= v_entry;
                  l0_d_ctx_reg  <= priv_mode_i & mstatus_sum_i & mstatus_mxr_i;
                  if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '0') then
                    l0_d_rd_ok_r <= '1';
                  else
                    l0_d_rd_ok_r <= '0';
                  end if;
                  if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '1') then
                    l0_d_wr_ok_r <= '1';
                  else
                    l0_d_wr_ok_r <= '0';
                  end if;
                end if;
                if repl_idx_reg = G_TLB_ENTRIES - 1 then
                  repl_idx_reg <= 0;
                else
                  repl_idx_reg <= repl_idx_reg + 1;
                end if;
                state_reg <= PTW_IDLE;
              end if;
            else
              -- Pointer to Level 0 table
              v_pte_ppn    := unsigned(v_pte(31 downto 10));
              v_next_pa    := (v_pte_ppn & to_unsigned(0, 12)) + resize(unsigned(walk_va_reg(21 downto 12)) & "00", 34);
              pte_addr_reg <= std_logic_vector(v_next_pa(31 downto 0));
              state_reg    <= PTW_L0_REQ;
            end if;

          when PTW_L0_REQ =>
            if mem_rdy_i = '1' then
              state_reg <= PTW_L0_WAIT;
            end if;

          when PTW_L0_WAIT =>
            v_pte := std_logic_vector(resize(unsigned(dmem0_rsp_i.rdata), 32));
            if v_pte(0) = '0' or (v_pte(1) = '0' and v_pte(2) = '1') or (v_pte(1) = '0' and v_pte(3) = '0') then
              state_reg <= PTW_FAULT;
            else
              v_entry.valid   := '1';
              v_entry.is_mega := '0';
              v_entry.glob    := v_pte(5);
              v_entry.asid    := v_asid;
              v_entry.vpn     := walk_va_reg(31 downto 12);
              v_entry.ppn     := v_pte(31 downto 10);
              v_entry.perm    := v_pte(7 downto 0);
              tlb_reg(repl_idx_reg) <= v_entry;
              if walk_fetch_r = '1' then
                last_itlb_reg <= v_entry;
                l0_i_ctx_reg  <= priv_mode_i;
                if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '1', '0') then
                  l0_i_ex_ok_r <= '1';
                else
                  l0_i_ex_ok_r <= '0';
                end if;
              else
                last_dtlb_reg <= v_entry;
                l0_d_ctx_reg  <= priv_mode_i & mstatus_sum_i & mstatus_mxr_i;
                if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '0') then
                  l0_d_rd_ok_r <= '1';
                else
                  l0_d_rd_ok_r <= '0';
                end if;
                if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '1') then
                  l0_d_wr_ok_r <= '1';
                else
                  l0_d_wr_ok_r <= '0';
                end if;
              end if;
              if repl_idx_reg = G_TLB_ENTRIES - 1 then
                repl_idx_reg <= 0;
              else
                repl_idx_reg <= repl_idx_reg + 1;
              end if;
              state_reg <= PTW_IDLE;
            end if;

          when PTW_FAULT =>
            state_reg <= PTW_IDLE;
        end case;
      end if;
    end if;
  end process p_seq;

end architecture rtl;
