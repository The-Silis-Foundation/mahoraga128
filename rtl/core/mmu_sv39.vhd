-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.8 - Parameterized Sv39 MMU & 2-Tier TLB (XLEN = 64)
-- 100% Vendor-Independent VHDL-2008
-- Active only when XLEN = 64, G_MMU_EN = true, satp.MODE = 8, priv /= M-mode.
--
-- Supports 3-level Sv39 page-table walks:
--   - Level 2 (VPN[2], 1 GiB gigapages)
--   - Level 1 (VPN[1], 2 MiB megapages)
--   - Level 0 (VPN[0], 4 KiB pages)
--   - 64-bit PTEs, ASID-tagged TLB, SUM/MXR/U/A/D/G/X/W/R/V checks
--   - Canonical VA[63:39] check & registered PTW_FAULT (causes 12/13/15)
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity mmu_sv39 is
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
    -- External stall handshake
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
end entity mmu_sv39;

architecture rtl of mmu_sv39 is
  -- pg_sz: "00" = 4 KiB, "01" = 2 MiB megapage, "10" = 1 GiB gigapage
  type tlb_entry_t is record
    valid : std_logic;
    pg_sz : std_logic_vector(1 downto 0);
    glob  : std_logic;
    asid  : std_logic_vector(15 downto 0);
    vpn   : std_logic_vector(26 downto 0); -- VA[38:12]
    ppn   : std_logic_vector(43 downto 0); -- PA[55:12]
    perm  : std_logic_vector(7 downto 0);  -- [7:0] = D,A,G,U,X,W,R,V
  end record tlb_entry_t;

  constant TLB_ZERO : tlb_entry_t := (
    valid => '0',
    pg_sz => "00",
    glob  => '0',
    asid  => (others => '0'),
    vpn   => (others => '0'),
    ppn   => (others => '0'),
    perm  => (others => '0')
  );

  type tlb_arr_t is array (0 to G_TLB_ENTRIES - 1) of tlb_entry_t;
  type ptw_state_t is (
    PTW_IDLE, PTW_LOOKUP,
    PTW_L2_REQ, PTW_L2_WAIT,
    PTW_L1_REQ, PTW_L1_WAIT,
    PTW_L0_REQ, PTW_L0_WAIT,
    PTW_FAULT
  );

  signal tlb_reg       : tlb_arr_t := (others => TLB_ZERO);
  signal last_itlb_reg : tlb_entry_t := TLB_ZERO;
  signal last_dtlb_reg : tlb_entry_t := TLB_ZERO;
  signal l0_i_ctx_reg  : std_logic_vector(1 downto 0) := (others => '0');
  signal l0_i_ex_ok_r  : std_logic := '0';
  signal l0_d_ctx_reg  : std_logic_vector(3 downto 0) := (others => '0');
  signal l0_d_rd_ok_r  : std_logic := '0';
  signal l0_d_wr_ok_r  : std_logic := '0';
  signal repl_idx_reg  : natural range 0 to G_TLB_ENTRIES - 1 := 0;
  signal state_reg     : ptw_state_t := PTW_IDLE;
  signal walk_va_reg   : std_logic_vector(63 downto 0) := (others => '0');
  signal walk_fetch_r  : std_logic := '0';
  signal walk_store_r  : std_logic := '0';
  signal pte_addr_reg  : std_logic_vector(63 downto 0) := (others => '0');

  function is_canonical(va : std_logic_vector(63 downto 0)) return boolean is
    variable v_top : std_logic_vector(24 downto 0);
  begin
    v_top := va(63 downto 39);
    if va(38) = '1' then
      return (v_top = (24 downto 0 => '1'));
    else
      return (v_top = (24 downto 0 => '0'));
    end if;
  end function;

  function entry_match(
    e    : tlb_entry_t;
    asid : std_logic_vector(15 downto 0);
    va   : std_logic_vector(63 downto 0)
  ) return boolean is
  begin
    if e.valid = '1' and (e.glob = '1' or e.asid = asid) and is_canonical(va) then
      case e.pg_sz is
        when "10"   => return (e.vpn(26 downto 18) = va(38 downto 30)); -- 1 GiB
        when "01"   => return (e.vpn(26 downto 9)  = va(38 downto 21)); -- 2 MiB
        when others => return (e.vpn = va(38 downto 12));               -- 4 KiB
      end case;
    end if;
    return false;
  end function;

  function entry_pa(
    e  : tlb_entry_t;
    va : std_logic_vector(63 downto 0)
  ) return std_logic_vector is
    variable v_pa : std_logic_vector(63 downto 0) := (others => '0');
  begin
    case e.pg_sz is
      when "10" =>
        v_pa(55 downto 30) := e.ppn(43 downto 18);
        v_pa(29 downto 0)  := va(29 downto 0);
      when "01" =>
        v_pa(55 downto 21) := e.ppn(43 downto 9);
        v_pa(20 downto 0)  := va(20 downto 0);
      when others =>
        v_pa(55 downto 12) := e.ppn(43 downto 0);
        v_pa(11 downto 0)  := va(11 downto 0);
    end case;
    return v_pa;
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

  function satp_sv39_en(s : xlen_t) return boolean is
    variable v64 : std_logic_vector(63 downto 0);
  begin
    v64 := std_logic_vector(resize(unsigned(s), 64));
    return (XLEN = 64) and (v64(63 downto 60) = x"8");
  end function;

  function satp_asid(s : xlen_t) return std_logic_vector is
    variable v64 : std_logic_vector(63 downto 0);
  begin
    v64 := std_logic_vector(resize(unsigned(s), 64));
    return v64(59 downto 44);
  end function;

  function satp_ppn(s : xlen_t) return std_logic_vector is
    variable v64 : std_logic_vector(63 downto 0);
  begin
    v64 := std_logic_vector(resize(unsigned(s), 64));
    return v64(43 downto 0);
  end function;

begin

  p_comb : process (all)
    variable v_xlate : boolean;
    variable v_asid  : std_logic_vector(15 downto 0);
    variable v_va_i  : std_logic_vector(63 downto 0);
    variable v_va_d  : std_logic_vector(63 downto 0);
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

    v_xlate := satp_sv39_en(satp_i) and (priv_mode_i /= PRIV_M);
    v_asid  := satp_asid(satp_i);
    v_va_i  := std_logic_vector(resize(unsigned(core_imem_req_i.addr), 64));
    v_va_d  := std_logic_vector(resize(unsigned(core_dmem0_req_i.addr), 64));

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

      when PTW_L2_REQ | PTW_L1_REQ | PTW_L0_REQ =>
        mmu_stall_o            <= '1';
        phys_imem_req_o.en     <= '0';
        phys_dmem0_req_o.en    <= '1';
        phys_dmem0_req_o.we    <= '0';
        phys_dmem0_req_o.wstrb <= (others => '0');
        phys_dmem0_req_o.addr  <= std_logic_vector(resize(unsigned(pte_addr_reg), XLEN));

      when PTW_L2_WAIT | PTW_L1_WAIT | PTW_L0_WAIT =>
        mmu_stall_o         <= '1';
        phys_imem_req_o.en  <= '0';
        phys_dmem0_req_o.en <= '0';
        phys_dmem0_req_o.we <= '0';

      when PTW_FAULT =>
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

  p_seq : process (clk_i)
    variable v_xlate    : boolean;
    variable v_asid     : std_logic_vector(15 downto 0);
    variable v_root_ppn : unsigned(43 downto 0);
    variable v_va_i     : std_logic_vector(63 downto 0);
    variable v_va_d     : std_logic_vector(63 downto 0);
    variable v_ihit     : boolean;
    variable v_dhit     : boolean;
    variable v_iok      : boolean;
    variable v_dok      : boolean;
    variable v_hit      : boolean;
    variable v_entry    : tlb_entry_t;
    variable v_pte      : std_logic_vector(63 downto 0);
    variable v_pte_ppn  : unsigned(43 downto 0);
    variable v_next_pa  : unsigned(63 downto 0);
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' or sfence_i = '1' then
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
        if rst_i = '1' then
          walk_va_reg  <= (others => '0');
          walk_fetch_r <= '0';
          walk_store_r <= '0';
          pte_addr_reg <= (others => '0');
        end if;
      else
        v_xlate    := satp_sv39_en(satp_i) and (priv_mode_i /= PRIV_M);
        v_asid     := satp_asid(satp_i);
        v_root_ppn := unsigned(satp_ppn(satp_i));
        v_va_i     := std_logic_vector(resize(unsigned(core_imem_req_i.addr), 64));
        v_va_d     := std_logic_vector(resize(unsigned(core_dmem0_req_i.addr), 64));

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
                if v_dhit or not is_canonical(v_va_d) then
                  state_reg <= PTW_FAULT;
                else
                  state_reg <= PTW_LOOKUP;
                end if;
              elsif core_imem_req_i.en = '1' and not v_iok then
                walk_va_reg  <= v_va_i;
                walk_fetch_r <= '1';
                walk_store_r <= '0';
                if v_ihit or not is_canonical(v_va_i) then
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
                l0_i_ex_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '1', '0') else '0';
              else
                last_dtlb_reg <= v_entry;
                l0_d_ctx_reg  <= priv_mode_i & mstatus_sum_i & mstatus_mxr_i;
                l0_d_rd_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '0') else '0';
                l0_d_wr_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '1') else '0';
              end if;
              if check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, walk_fetch_r, walk_store_r) then
                state_reg <= PTW_IDLE;
              else
                state_reg <= PTW_FAULT;
              end if;
            else
              v_next_pa    := resize(v_root_ppn & to_unsigned(0, 12), 64) +
                              resize(unsigned(walk_va_reg(38 downto 30)) & "000", 64);
              pte_addr_reg <= std_logic_vector(v_next_pa);
              state_reg    <= PTW_L2_REQ;
            end if;

          when PTW_L2_REQ =>
            if mem_rdy_i = '1' then
              state_reg <= PTW_L2_WAIT;
            end if;

          when PTW_L2_WAIT =>
            v_pte := std_logic_vector(resize(unsigned(dmem0_rsp_i.rdata), 64));
            if v_pte(0) = '0' or (v_pte(1) = '0' and v_pte(2) = '1') then
              state_reg <= PTW_FAULT;
            elsif v_pte(1) = '1' or v_pte(3) = '1' then
              -- 1 GiB gigapage leaf (PPN[17:0] must be zero)
              if unsigned(v_pte(27 downto 10)) /= 0 then
                state_reg <= PTW_FAULT;
              else
                v_entry.valid := '1';
                v_entry.pg_sz := "10";
                v_entry.glob  := v_pte(5);
                v_entry.asid  := v_asid;
                v_entry.vpn   := walk_va_reg(38 downto 12);
                v_entry.ppn   := v_pte(53 downto 10);
                v_entry.perm  := v_pte(7 downto 0);
                tlb_reg(repl_idx_reg) <= v_entry;
                if walk_fetch_r = '1' then
                  last_itlb_reg <= v_entry;
                  l0_i_ctx_reg  <= priv_mode_i;
                  l0_i_ex_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '1', '0') else '0';
                else
                  last_dtlb_reg <= v_entry;
                  l0_d_ctx_reg  <= priv_mode_i & mstatus_sum_i & mstatus_mxr_i;
                  l0_d_rd_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '0') else '0';
                  l0_d_wr_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '1') else '0';
                end if;
                if repl_idx_reg = G_TLB_ENTRIES - 1 then repl_idx_reg <= 0; else repl_idx_reg <= repl_idx_reg + 1; end if;
                state_reg <= PTW_IDLE;
              end if;
            else
              v_pte_ppn    := unsigned(v_pte(53 downto 10));
              v_next_pa    := resize(v_pte_ppn & to_unsigned(0, 12), 64) +
                              resize(unsigned(walk_va_reg(29 downto 21)) & "000", 64);
              pte_addr_reg <= std_logic_vector(v_next_pa);
              state_reg    <= PTW_L1_REQ;
            end if;

          when PTW_L1_REQ =>
            if mem_rdy_i = '1' then
              state_reg <= PTW_L1_WAIT;
            end if;

          when PTW_L1_WAIT =>
            v_pte := std_logic_vector(resize(unsigned(dmem0_rsp_i.rdata), 64));
            if v_pte(0) = '0' or (v_pte(1) = '0' and v_pte(2) = '1') then
              state_reg <= PTW_FAULT;
            elsif v_pte(1) = '1' or v_pte(3) = '1' then
              -- 2 MiB megapage leaf (PPN[8:0] must be zero)
              if unsigned(v_pte(18 downto 10)) /= 0 then
                state_reg <= PTW_FAULT;
              else
                v_entry.valid := '1';
                v_entry.pg_sz := "01";
                v_entry.glob  := v_pte(5);
                v_entry.asid  := v_asid;
                v_entry.vpn   := walk_va_reg(38 downto 12);
                v_entry.ppn   := v_pte(53 downto 10);
                v_entry.perm  := v_pte(7 downto 0);
                tlb_reg(repl_idx_reg) <= v_entry;
                if walk_fetch_r = '1' then
                  last_itlb_reg <= v_entry;
                  l0_i_ctx_reg  <= priv_mode_i;
                  l0_i_ex_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '1', '0') else '0';
                else
                  last_dtlb_reg <= v_entry;
                  l0_d_ctx_reg  <= priv_mode_i & mstatus_sum_i & mstatus_mxr_i;
                  l0_d_rd_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '0') else '0';
                  l0_d_wr_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '1') else '0';
                end if;
                if repl_idx_reg = G_TLB_ENTRIES - 1 then repl_idx_reg <= 0; else repl_idx_reg <= repl_idx_reg + 1; end if;
                state_reg <= PTW_IDLE;
              end if;
            else
              v_pte_ppn    := unsigned(v_pte(53 downto 10));
              v_next_pa    := resize(v_pte_ppn & to_unsigned(0, 12), 64) +
                              resize(unsigned(walk_va_reg(20 downto 12)) & "000", 64);
              pte_addr_reg <= std_logic_vector(v_next_pa);
              state_reg    <= PTW_L0_REQ;
            end if;

          when PTW_L0_REQ =>
            if mem_rdy_i = '1' then
              state_reg <= PTW_L0_WAIT;
            end if;

          when PTW_L0_WAIT =>
            v_pte := std_logic_vector(resize(unsigned(dmem0_rsp_i.rdata), 64));
            if v_pte(0) = '0' or (v_pte(1) = '0' and v_pte(2) = '1') or (v_pte(1) = '0' and v_pte(3) = '0') then
              state_reg <= PTW_FAULT;
            else
              v_entry.valid := '1';
              v_entry.pg_sz := "00";
              v_entry.glob  := v_pte(5);
              v_entry.asid  := v_asid;
              v_entry.vpn   := walk_va_reg(38 downto 12);
              v_entry.ppn   := v_pte(53 downto 10);
              v_entry.perm  := v_pte(7 downto 0);
              tlb_reg(repl_idx_reg) <= v_entry;
              if walk_fetch_r = '1' then
                last_itlb_reg <= v_entry;
                l0_i_ctx_reg  <= priv_mode_i;
                l0_i_ex_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '1', '0') else '0';
              else
                last_dtlb_reg <= v_entry;
                l0_d_ctx_reg  <= priv_mode_i & mstatus_sum_i & mstatus_mxr_i;
                l0_d_rd_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '0') else '0';
                l0_d_wr_ok_r  <= '1' when check_perm(v_entry.perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', '1') else '0';
              end if;
              if repl_idx_reg = G_TLB_ENTRIES - 1 then repl_idx_reg <= 0; else repl_idx_reg <= repl_idx_reg + 1; end if;
              state_reg <= PTW_IDLE;
            end if;

          when PTW_FAULT =>
            state_reg <= PTW_IDLE;
        end case;
      end if;
    end if;
  end process p_seq;

end architecture rtl;
