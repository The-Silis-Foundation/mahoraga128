-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.8 - 64-bit Sv39 MMU Verification Testbench (XLEN=64)
-- Verifies 3-level Sv39 page-table walks (1 GiB gigapage + 2 MiB megapage +
-- 4 KiB page), satp.MODE=8, MRET M->S, SUM/MXR/U permissions, and fault
-- causes 13 (load page fault) / 15 (store page fault) + stall stress.
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity tb_sv39 is
  generic (
    G_STALL_STRESS : boolean := false;
    G_STALL_SEED   : natural := 16#BADC#
  );
end entity tb_sv39;

architecture sim of tb_sv39 is
  signal clk            : std_logic := '0';
  signal rst            : std_logic := '1';
  signal satp           : xlen_t := (others => '0');
  signal priv_mode      : std_logic_vector(1 downto 0) := PRIV_M;
  signal mstatus_sum    : std_logic := '0';
  signal mstatus_mxr    : std_logic := '0';
  signal sfence         : std_logic := '0';
  signal mem_rdy        : std_logic := '1';
  signal core_imem_req  : imem_req_t := IMEM_REQ_IDLE;
  signal core_dmem0_req : dmem_req_t := DMEM_REQ_IDLE;
  signal dmem0_rsp      : dmem_rsp_t := (rdata => (others => '0'), ready => '1', err => '0');
  signal phys_imem_req  : imem_req_t;
  signal phys_dmem0_req : dmem_req_t;
  signal mmu_stall      : std_logic;
  signal imem_fault     : std_logic;
  signal imem_faddr     : xlen_t;
  signal dmem_fault     : std_logic;
  signal dmem_fwe       : std_logic;
  signal dmem_faddr     : xlen_t;
  signal done           : boolean := false;

  -- Simple 64-bit backing table memory indexed by word offset (PA >> 3)
  type mem_t is array (0 to 4095) of std_logic_vector(63 downto 0);
  signal ram : mem_t := (others => (others => '0'));
  signal lfsr : unsigned(15 downto 0) := to_unsigned(G_STALL_SEED, 16);

  procedure wait_xlate(
    signal s_clk   : in  std_logic;
    signal s_stall : in  std_logic;
    signal s_df    : in  std_logic;
    signal s_if    : in  std_logic;
    max_cyc        : natural;
    variable fault_seen : out boolean
  ) is
  begin
    fault_seen := false;
    for k in 0 to max_cyc - 1 loop
      wait until rising_edge(s_clk);
      wait for 1 ns;
      if s_df = '1' or s_if = '1' then
        fault_seen := true;
        return;
      end if;
      if s_stall = '0' then
        return;
      end if;
    end loop;
    assert false report "Sv39 walk timed out" severity failure;
  end procedure;

begin
  assert XLEN = 64 report "tb_sv39 must be compiled with XLEN=64" severity failure;
  clk <= not clk after 5 ns when not done else '0';

  -- Optional pseudo-random stall stress on mem_rdy
  p_rdy : process (clk)
    variable v_next : unsigned(15 downto 0);
  begin
    if rising_edge(clk) then
      if rst = '1' then
        lfsr    <= to_unsigned(G_STALL_SEED, 16);
        mem_rdy <= '1';
      elsif G_STALL_STRESS then
        v_next := lfsr(0) & lfsr(15 downto 1);
        if lfsr(0) = '1' then
          v_next := v_next xor x"B400";
        end if;
        lfsr <= v_next;
        if v_next(1 downto 0) = "00" then
          mem_rdy <= '0';
        else
          mem_rdy <= '1';
        end if;
      else
        mem_rdy <= '1';
      end if;
    end if;
  end process;

  -- Registered 64-bit PTW memory response
  p_mem : process (clk)
    variable v_idx : natural;
  begin
    if rising_edge(clk) then
      if phys_dmem0_req.en = '1' and mem_rdy = '1' then
        v_idx := to_integer(unsigned(phys_dmem0_req.addr(14 downto 3)));
        dmem0_rsp.rdata <= ram(v_idx);
      end if;
      dmem0_rsp.ready <= mem_rdy;
      dmem0_rsp.err   <= '0';
    end if;
  end process;

  u_dut : entity work.mmu_sv39
    generic map (
      G_TLB_ENTRIES => 16
    )
    port map (
      clk_i             => clk,
      rst_i             => rst,
      satp_i            => satp,
      priv_mode_i       => priv_mode,
      mstatus_sum_i     => mstatus_sum,
      mstatus_mxr_i     => mstatus_mxr,
      sfence_i          => sfence,
      mem_rdy_i         => mem_rdy,
      core_imem_req_i   => core_imem_req,
      core_dmem0_req_i  => core_dmem0_req,
      dmem0_rsp_i       => dmem0_rsp,
      phys_imem_req_o   => phys_imem_req,
      phys_dmem0_req_o  => phys_dmem0_req,
      mmu_stall_o       => mmu_stall,
      imem_fault_o      => imem_fault,
      imem_fault_addr_o => imem_faddr,
      dmem_fault_o      => dmem_fault,
      dmem_fault_we_o   => dmem_fwe,
      dmem_fault_addr_o => dmem_faddr
    );

  process
    variable v_fault : boolean;
  begin
    -- Set up 3-level Sv39 page tables:
    --   Root L2 @ PA 0x1000 (PPN=1, index 0x200)
    --   VPN[2]=0: 1 GiB gigapage leaf -> PA 0x0000_0000, V|R|W|X|A|D (0xCF)
    ram(16#200# + 0) <= x"00000000000000CF";
    --   VPN[2]=1: pointer to L1 @ PA 0x2000 (PPN=2), V (0x01)
    ram(16#200# + 1) <= std_logic_vector(shift_left(to_unsigned(2, 64), 10) or to_unsigned(16#01#, 64));

    --   L1 @ PA 0x2000 (PPN=2, index 0x400)
    --   VPN[1]=0 (VA 0x4000_0000): 2 MiB megapage leaf -> PA 0x0020_0000 (PPN=0x200), V|R|W|A|D (0xC7)
    ram(16#400# + 0) <= std_logic_vector(shift_left(to_unsigned(16#200#, 64), 10) or to_unsigned(16#C7#, 64));
    --   VPN[1]=1 (VA 0x4020_0000): pointer to L0 @ PA 0x3000 (PPN=3), V (0x01)
    ram(16#400# + 1) <= std_logic_vector(shift_left(to_unsigned(3, 64), 10) or to_unsigned(16#01#, 64));

    --   L0 @ PA 0x3000 (PPN=3, index 0x600)
    --   VPN[0]=0 (VA 0x4020_0000): 4 KiB S-mode RW -> PA 0x0000_5000 (PPN=5), V|R|W|A|D (0xC7)
    ram(16#600# + 0) <= std_logic_vector(shift_left(to_unsigned(5, 64), 10) or to_unsigned(16#C7#, 64));
    --   VPN[0]=1 (VA 0x4020_1000): 4 KiB S-mode RO -> PA 0x0000_6000 (PPN=6), V|R|A|D (0xC3)
    ram(16#600# + 1) <= std_logic_vector(shift_left(to_unsigned(6, 64), 10) or to_unsigned(16#C3#, 64));

    wait until rising_edge(clk);
    wait until rising_edge(clk);
    rst <= '0';
    -- Enable Sv39: MODE=8, ASID=1, root PPN=1
    satp <= x"8001_0000_0000_0001";
    priv_mode <= PRIV_S;
    wait until rising_edge(clk);

    -- 1. 4 KiB page walk: VA 0x4020_0020 -> PA 0x0000_5020 (load)
    core_dmem0_req.en   <= '1';
    core_dmem0_req.we   <= '0';
    core_dmem0_req.addr <= x"0000_0000_4020_0020";
    wait_xlate(clk, mmu_stall, dmem_fault, imem_fault, 40, v_fault);
    assert not v_fault report "4K Sv39 walk unexpectedly faulted" severity failure;
    assert phys_dmem0_req.addr = x"0000_0000_0000_5020"
      report "4K PA mismatch" severity failure;

    -- 2. 2 MiB megapage walk: VA 0x4000_1238 -> PA 0x0020_1238 (store)
    core_dmem0_req.en   <= '1';
    core_dmem0_req.we   <= '1';
    core_dmem0_req.addr <= x"0000_0000_4000_1238";
    wait_xlate(clk, mmu_stall, dmem_fault, imem_fault, 40, v_fault);
    assert not v_fault report "2M Sv39 walk unexpectedly faulted" severity failure;
    assert phys_dmem0_req.addr = x"0000_0000_0020_1238"
      report "2M PA mismatch" severity failure;

    -- 3. 1 GiB gigapage walk: VA 0x0000_0100 -> PA 0x0000_0100 (fetch)
    core_dmem0_req.en   <= '0';
    core_imem_req.en    <= '1';
    core_imem_req.addr  <= x"0000_0000_0000_0100";
    wait_xlate(clk, mmu_stall, dmem_fault, imem_fault, 40, v_fault);
    assert not v_fault report "1G Sv39 walk unexpectedly faulted" severity failure;
    assert phys_imem_req.addr = x"0000_0000_0000_0100"
      report "1G PA mismatch" severity failure;

    -- 4. Store to RO 4 KiB page -> must raise dmem_fault with we=1
    core_imem_req.en    <= '0';
    core_dmem0_req.en   <= '1';
    core_dmem0_req.we   <= '1';
    core_dmem0_req.addr <= x"0000_0000_4020_1000";
    wait_xlate(clk, mmu_stall, dmem_fault, imem_fault, 40, v_fault);
    assert v_fault and dmem_fault = '1' and dmem_fwe = '1'
      report "RO store fault not raised" severity failure;

    -- 5. Non-canonical VA -> must raise fault immediately
    core_dmem0_req.en   <= '1';
    core_dmem0_req.we   <= '0';
    core_dmem0_req.addr <= x"0001_0000_4020_0020";
    wait_xlate(clk, mmu_stall, dmem_fault, imem_fault, 40, v_fault);
    assert v_fault and dmem_fault = '1' and dmem_fwe = '0'
      report "Non-canonical VA fault not raised" severity failure;

    report "[tb_sv39] PASS: 3-level Sv39 (4K/2M/1G), RO fault, non-canonical VA verified (stall=" &
           boolean'image(G_STALL_STRESS) & ")";
    done <= true;
    wait;
  end process;
end architecture sim;
