-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.6 - Parameterized Sv32 MMU & Fully-Associative TLB
-- 100% Vendor-Independent VHDL-2008
-- Active only when G_MMU_EN = true, satp.MODE = 1, and priv_mode /= M-mode.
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
  type ptw_state_t is (PTW_IDLE, PTW_L1_REQ, PTW_L1_WAIT, PTW_L0_REQ, PTW_L0_WAIT, PTW_FAULT);

  signal tlb_reg       : tlb_arr_t := (others => TLB_ZERO);
  signal repl_idx_reg  : natural range 0 to G_TLB_ENTRIES - 1 := 0;
  signal state_reg     : ptw_state_t := PTW_IDLE;
  signal walk_va_reg   : std_logic_vector(31 downto 0) := (others => '0');
  signal walk_fetch_r  : std_logic := '0';
  signal walk_store_r  : std_logic := '0';
  signal pte_addr_reg  : std_logic_vector(31 downto 0) := (others => '0');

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

  -- Combinational TLB lookup, bypass, and PTW request muxing
  p_comb : process (all)
    variable v_xlate     : boolean;
    variable v_asid      : std_logic_vector(8 downto 0);
    variable v_root_ppn  : unsigned(21 downto 0);
    variable v_va_i      : std_logic_vector(31 downto 0);
    variable v_va_d      : std_logic_vector(31 downto 0);
    variable v_ihit      : boolean;
    variable v_dhit      : boolean;
    variable v_iok       : boolean;
    variable v_dok       : boolean;
    variable v_ipa       : std_logic_vector(31 downto 0);
    variable v_dpa       : std_logic_vector(31 downto 0);
    variable v_match     : boolean;
  begin
    phys_imem_req_o   <= core_imem_req_i;
    phys_dmem0_req_o  <= core_dmem0_req_i;
    mmu_stall_o       <= '0';
    imem_fault_o      <= '0';
    imem_fault_addr_o <= (others => '0');
    dmem_fault_o      <= '0';
    dmem_fault_we_o   <= '0';
    dmem_fault_addr_o <= (others => '0');

    v_xlate    := (satp_i(31) = '1') and (priv_mode_i /= PRIV_M);
    v_asid     := satp_i(30 downto 22);
    v_root_ppn := unsigned(satp_i(21 downto 0));
    v_va_i     := std_logic_vector(resize(unsigned(core_imem_req_i.addr), 32));
    v_va_d     := std_logic_vector(resize(unsigned(core_dmem0_req_i.addr), 32));

    v_ihit := false; v_iok := false; v_ipa := v_va_i;
    v_dhit := false; v_dok := false; v_dpa := v_va_d;

    if v_xlate then
      for i in 0 to G_TLB_ENTRIES - 1 loop
        if tlb_reg(i).valid = '1' and (tlb_reg(i).glob = '1' or tlb_reg(i).asid = v_asid) then
          -- Data TLB match
          if tlb_reg(i).is_mega = '1' then
            v_match := (tlb_reg(i).vpn(19 downto 10) = v_va_d(31 downto 22));
          else
            v_match := (tlb_reg(i).vpn = v_va_d(31 downto 12));
          end if;
          if v_match and not v_dhit then
            v_dhit := true;
            if tlb_reg(i).is_mega = '1' then
              v_dpa := tlb_reg(i).ppn(19 downto 10) & v_va_d(21 downto 0);
            else
              v_dpa := tlb_reg(i).ppn(19 downto 0) & v_va_d(11 downto 0);
            end if;
            v_dok := check_perm(tlb_reg(i).perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '0', core_dmem0_req_i.we);
          end if;

          -- Instruction TLB match
          if tlb_reg(i).is_mega = '1' then
            v_match := (tlb_reg(i).vpn(19 downto 10) = v_va_i(31 downto 22));
          else
            v_match := (tlb_reg(i).vpn = v_va_i(31 downto 12));
          end if;
          if v_match and not v_ihit then
            v_ihit := true;
            if tlb_reg(i).is_mega = '1' then
              v_ipa := tlb_reg(i).ppn(19 downto 10) & v_va_i(21 downto 0);
            else
              v_ipa := tlb_reg(i).ppn(19 downto 0) & v_va_i(11 downto 0);
            end if;
            v_iok := check_perm(tlb_reg(i).perm, priv_mode_i, mstatus_sum_i, mstatus_mxr_i, '1', '0');
          end if;
        end if;
      end loop;
    end if;

    case state_reg is
      when PTW_IDLE =>
        if v_xlate then
          -- Data translation
          if core_dmem0_req_i.en = '1' then
            if v_dhit then
              if v_dok then
                phys_dmem0_req_o.addr <= std_logic_vector(resize(unsigned(v_dpa), XLEN));
              else
                phys_dmem0_req_o.en <= '0';
                phys_dmem0_req_o.we <= '0';
                dmem_fault_o        <= '1';
                dmem_fault_we_o     <= core_dmem0_req_i.we;
                dmem_fault_addr_o   <= core_dmem0_req_i.addr;
              end if;
            else
              mmu_stall_o           <= '1';
              phys_dmem0_req_o.en   <= '0';
              phys_dmem0_req_o.we   <= '0';
              phys_imem_req_o.en    <= '0';
            end if;
          end if;
          -- Instruction translation (when DMEM did not miss)
          if core_imem_req_i.en = '1' and not (core_dmem0_req_i.en = '1' and not v_dhit) then
            if v_ihit then
              if v_iok then
                phys_imem_req_o.addr <= std_logic_vector(resize(unsigned(v_ipa), XLEN));
              else
                phys_imem_req_o.en <= '0';
                imem_fault_o       <= '1';
                imem_fault_addr_o  <= core_imem_req_i.addr;
              end if;
            else
              mmu_stall_o           <= '1';
              phys_dmem0_req_o.en   <= '0';
              phys_dmem0_req_o.we   <= '0';
              phys_imem_req_o.en    <= '0';
            end if;
          end if;
        end if;

      when PTW_L1_REQ | PTW_L0_REQ =>
        mmu_stall_o           <= '1';
        phys_imem_req_o.en    <= '0';
        phys_dmem0_req_o.en   <= '1';
        phys_dmem0_req_o.we   <= '0';
        phys_dmem0_req_o.wstrb <= (others => '0');
        phys_dmem0_req_o.addr <= std_logic_vector(resize(unsigned(pte_addr_reg), XLEN));

      when PTW_L1_WAIT | PTW_L0_WAIT =>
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

  -- Sequential PTW FSM & TLB fill/flush
  p_seq : process (clk_i)
    variable v_xlate    : boolean;
    variable v_asid     : std_logic_vector(8 downto 0);
    variable v_root_ppn : unsigned(21 downto 0);
    variable v_va_i     : std_logic_vector(31 downto 0);
    variable v_va_d     : std_logic_vector(31 downto 0);
    variable v_ihit     : boolean;
    variable v_dhit     : boolean;
    variable v_match    : boolean;
    variable v_pte      : std_logic_vector(31 downto 0);
    variable v_pte_ppn  : unsigned(21 downto 0);
    variable v_next_pa  : unsigned(33 downto 0);
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        tlb_reg      <= (others => TLB_ZERO);
        repl_idx_reg <= 0;
        state_reg    <= PTW_IDLE;
        walk_va_reg  <= (others => '0');
        walk_fetch_r <= '0';
        walk_store_r <= '0';
        pte_addr_reg <= (others => '0');
      elsif sfence_i = '1' then
        tlb_reg      <= (others => TLB_ZERO);
        repl_idx_reg <= 0;
        state_reg    <= PTW_IDLE;
      else
        v_xlate    := (satp_i(31) = '1') and (priv_mode_i /= PRIV_M);
        v_asid     := satp_i(30 downto 22);
        v_root_ppn := unsigned(satp_i(21 downto 0));
        v_va_i     := std_logic_vector(resize(unsigned(core_imem_req_i.addr), 32));
        v_va_d     := std_logic_vector(resize(unsigned(core_dmem0_req_i.addr), 32));

        case state_reg is
          when PTW_IDLE =>
            if v_xlate then
              v_ihit := false;
              v_dhit := false;
              for i in 0 to G_TLB_ENTRIES - 1 loop
                if tlb_reg(i).valid = '1' and (tlb_reg(i).glob = '1' or tlb_reg(i).asid = v_asid) then
                  if tlb_reg(i).is_mega = '1' then
                    v_match := (tlb_reg(i).vpn(19 downto 10) = v_va_d(31 downto 22));
                  else
                    v_match := (tlb_reg(i).vpn = v_va_d(31 downto 12));
                  end if;
                  if v_match then v_dhit := true; end if;
                  if tlb_reg(i).is_mega = '1' then
                    v_match := (tlb_reg(i).vpn(19 downto 10) = v_va_i(31 downto 22));
                  else
                    v_match := (tlb_reg(i).vpn = v_va_i(31 downto 12));
                  end if;
                  if v_match then v_ihit := true; end if;
                end if;
              end loop;

              if core_dmem0_req_i.en = '1' and not v_dhit then
                walk_va_reg  <= v_va_d;
                walk_fetch_r <= '0';
                walk_store_r <= core_dmem0_req_i.we;
                v_next_pa    := (v_root_ppn & to_unsigned(0, 12)) + resize(unsigned(v_va_d(31 downto 22)) & "00", 34);
                pte_addr_reg <= std_logic_vector(v_next_pa(31 downto 0));
                state_reg    <= PTW_L1_REQ;
              elsif core_imem_req_i.en = '1' and not v_ihit then
                walk_va_reg  <= v_va_i;
                walk_fetch_r <= '1';
                walk_store_r <= '0';
                v_next_pa    := (v_root_ppn & to_unsigned(0, 12)) + resize(unsigned(v_va_i(31 downto 22)) & "00", 34);
                pte_addr_reg <= std_logic_vector(v_next_pa(31 downto 0));
                state_reg    <= PTW_L1_REQ;
              end if;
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
                tlb_reg(repl_idx_reg).valid   <= '1';
                tlb_reg(repl_idx_reg).is_mega <= '1';
                tlb_reg(repl_idx_reg).glob    <= v_pte(5);
                tlb_reg(repl_idx_reg).asid    <= v_asid;
                tlb_reg(repl_idx_reg).vpn     <= walk_va_reg(31 downto 12);
                tlb_reg(repl_idx_reg).ppn     <= v_pte(31 downto 10);
                tlb_reg(repl_idx_reg).perm    <= v_pte(7 downto 0);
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
              tlb_reg(repl_idx_reg).valid   <= '1';
              tlb_reg(repl_idx_reg).is_mega <= '0';
              tlb_reg(repl_idx_reg).glob    <= v_pte(5);
              tlb_reg(repl_idx_reg).asid    <= v_asid;
              tlb_reg(repl_idx_reg).vpn     <= walk_va_reg(31 downto 12);
              tlb_reg(repl_idx_reg).ppn     <= v_pte(31 downto 10);
              tlb_reg(repl_idx_reg).perm    <= v_pte(7 downto 0);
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
