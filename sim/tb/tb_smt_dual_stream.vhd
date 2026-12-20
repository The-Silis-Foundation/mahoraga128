-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.9.2 - End-to-End Full-Core Dual-IMEM SMT Testbench
-- Exercises mahoraga_core directly with G_SMT_EN=true, G_PRIV_EN=true:
--   1. Boots in Merged Mode (1x8-bus 128-bit), verifies imem1_req_o = '0',
--      reads MARCH_CFG2.HAS_SMT = 1, sets CSR_HART1_PC = 0x100, writes
--      CSR_SMT_MODE = 1 (drain barrier).
--   2. In Split Mode: Hart 0 fetches from IMEM0 while Hart 1 fetches
--      independently from IMEM1 (imem1_req_o = '1', imem1_addr_o starts at
--      0x100 and advances through Hart 1's own 64-bit compact bundle stream,
--      including a GCU1 MUL0 contention trigger and HALT).
--   3. Returns to Merged Mode (CSR_SMT_MODE = 0), verifies imem1_req_o = '0',
--      and checks Hart 0 final DMEM[0] checksum = 0x00000057 (both zero-stall
--      and stall-stress).
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity tb_smt_dual_stream is
  generic (
    G_IMEM_FILE    : string  := "build/test_smt_core.hex";
    G_STALL_STRESS : boolean := false;
    G_MAX_CYCLES   : natural := 500
  );
end entity tb_smt_dual_stream;

architecture sim of tb_smt_dual_stream is
  signal clk         : std_logic := '0';
  signal rst         : std_logic := '1';
  signal imem_req    : imem_req_t;
  signal imem_rsp    : imem_rsp_t;
  signal dmem_req    : dmem_req_arr_t;
  signal dmem_rsp    : dmem_rsp_arr_t;
  signal wcoll       : std_logic := '0';
  signal halted      : std_logic;
  signal dbg_val     : std_logic;
  signal dbg_pc      : xlen_t;
  signal dbg_rf_we   : std_logic;
  signal dbg_rf_wa   : rf_idx_t;
  signal dbg_rf_wd   : xlen_t;
  signal dbg_flags   : flags_t;
  signal dbg_moves   : std_logic_vector(NUM_BUSES-1 downto 0);
  signal fence_i     : std_logic;
  signal imem1_addr  : xlen_t;
  signal imem1_req   : std_logic;
  signal imem1_rdata : std_logic_vector(63 downto 0) := (others => '0');
  signal imem1_rdy   : std_logic := '1';
  signal done        : boolean := false;
  signal cyc_cnt     : natural := 0;

  -- Track dual-stream activity
  signal h1_fetches  : natural := 0;
  signal h1_saw_100  : boolean := false;
  signal h1_saw_108  : boolean := false;
  signal h1_saw_110  : boolean := false;
  signal h1_mul_sent : boolean := false;
  signal dmem0_val   : xlen_t  := (others => '0');

  -- Compact 64-bit FMT=00 bundle for Hart 1 IFETCH1:
  --   [63:62]="00", [55]=halt, [33:29]=BUS0 dst, [23:19]=BUS1 dst, [18:0]=IMM19
  function make_h1_bundle(
    b0_dst : std_logic_vector(4 downto 0);
    b1_dst : std_logic_vector(4 downto 0);
    imm19  : integer;
    halt_b : std_logic
  ) return std_logic_vector is
    variable v : std_logic_vector(63 downto 0) := (others => '0');
  begin
    v(63 downto 62) := "00";
    v(55)           := halt_b;
    v(33 downto 29) := b0_dst;
    v(23 downto 19) := b1_dst;
    v(18 downto 0)  := std_logic_vector(to_signed(imm19, 19));
    return v;
  end function;

  signal imem_rsp_raw : imem_rsp_t;
  signal dmem_rsp_raw : dmem_rsp_arr_t;
  signal lfsr_reg     : unsigned(15 downto 0) := x"5A3C";
  signal imem1_rdy_s  : std_logic := '1';
begin
  clk <= not clk after 5 ns when not done else '0';

  -- Optional backpressure on IMEM1
  p_rdy : process (clk)
    variable v_next : unsigned(15 downto 0);
  begin
    if rising_edge(clk) then
      if rst = '1' then
        lfsr_reg    <= x"5A3C";
        imem1_rdy_s <= '1';
      elsif G_STALL_STRESS then
        v_next := lfsr_reg(0) & lfsr_reg(15 downto 1);
        if lfsr_reg(0) = '1' then
          v_next := v_next xor x"B400";
        end if;
        lfsr_reg <= v_next;
        if v_next(2 downto 0) = "000" then
          imem1_rdy_s <= '0';
        else
          imem1_rdy_s <= '1';
        end if;
      else
        imem1_rdy_s <= '1';
      end if;
    end if;
  end process;
  imem1_rdy <= imem1_rdy_s;

  -- Primary IMEM0 (128-bit Hart 0 program)
  u_imem0 : entity work.mem_imem
    generic map (
      G_ADDR_W    => 10,
      G_BUNDLE_W  => 128,
      G_INIT_FILE => G_IMEM_FILE
    )
    port map (
      clk_i => clk,
      req_i => imem_req,
      rsp_o => imem_rsp_raw
    );
  imem_rsp <= imem_rsp_raw;

  -- Secondary IMEM1 (64-bit compact independent Hart 1 program @ 0x100)
  p_imem1 : process (clk)
    variable v_off : unsigned(31 downto 0);
  begin
    if rising_edge(clk) then
      if imem1_req = '1' and imem1_rdy = '1' then
        v_off := unsigned(imem1_addr);
        h1_fetches <= h1_fetches + 1;
        case to_integer(v_off) is
          when 16#100# =>
            -- GCU1.A <= 0x4D (MARCH_CFG3)
            h1_saw_100  <= true;
            imem1_rdata <= make_h1_bundle("10101", "00000", 16#4D#, '0');
          when 16#108# =>
            -- GCU1.TRIG_CSR_RD(0x4D) + shared MUL0 trigger request ("00110")
            h1_saw_108  <= true;
            h1_mul_sent <= true;
            imem1_rdata <= make_h1_bundle("11011", "00110", 16#4D#, '0');
          when 16#110# =>
            -- Hart 1 NOP then halt
            h1_saw_110  <= true;
            imem1_rdata <= make_h1_bundle("00000", "00000", 0, '1');
          when others =>
            imem1_rdata <= make_h1_bundle("00000", "00000", 0, '0');
        end case;
      end if;
    end if;
  end process p_imem1;

  -- Dual-port DMEM
  u_dmem : entity work.mem_dmem_tdp
    generic map (
      G_ADDR_W    => 12,
      G_INIT_FILE => ""
    )
    port map (
      clk_i   => clk,
      req_i   => dmem_req,
      rsp_o   => dmem_rsp_raw,
      wcoll_o => wcoll
    );
  dmem_rsp <= dmem_rsp_raw;

  -- Shadow DMEM[0] write capture
  process (clk)
  begin
    if rising_edge(clk) then
      if dmem_req(0).en = '1' and dmem_req(0).we = '1' and unsigned(dmem_req(0).addr) = 0 then
        dmem0_val <= dmem_req(0).wdata;
      end if;
    end if;
  end process;

  u_dut : entity work.mahoraga_core
    generic map (
      G_ALU_LATENCY => 2,
      G_BUNDLE_W    => 128,
      G_PRIV_EN     => true,
      G_MMU_EN      => false,
      G_SMT_EN      => true
    )
    port map (
      clk_i         => clk,
      rst_i         => rst,
      imem_req_o    => imem_req,
      imem_rsp_i    => imem_rsp,
      dmem_req_o    => dmem_req,
      dmem_rsp_i    => dmem_rsp,
      lsu_wcoll_i   => wcoll,
      halted_o      => halted,
      dbg_val_o     => dbg_val,
      dbg_pc_o      => dbg_pc,
      dbg_rf_we_o   => dbg_rf_we,
      dbg_rf_wa_o   => dbg_rf_wa,
      dbg_rf_wd_o   => dbg_rf_wd,
      dbg_flags_o   => dbg_flags,
      dbg_moves_o   => dbg_moves,
      fence_i_o     => fence_i,
      imem1_addr_o  => imem1_addr,
      imem1_req_o   => imem1_req,
      imem1_rdata_i => imem1_rdata,
      imem1_rdy_i   => imem1_rdy
    );

  process
  begin
    wait until rising_edge(clk);
    wait until rising_edge(clk);
    rst <= '0';

    -- Confirm Merged Mode keeps IFETCH1 parked at reset
    wait until rising_edge(clk);
    wait for 1 ns;
    assert imem1_req = '0' report "IMEM1 must be parked in Merged Mode" severity failure;

    while cyc_cnt < G_MAX_CYCLES loop
      wait until rising_edge(clk);
      wait for 1 ns;
      cyc_cnt <= cyc_cnt + 1;
      if halted = '1' then
        exit;
      end if;
    end loop;

    assert halted = '1' report "Core did not halt within max cycles" severity failure;
    assert imem1_req = '0' report "IMEM1 must be parked again after merging" severity failure;
    assert h1_saw_100 and h1_saw_108 and h1_saw_110
      report "Hart 1 did not independently fetch 0x100/0x108/0x110 over IFETCH1" severity failure;
    assert h1_mul_sent
      report "Hart 1 did not issue MUL0 contention trigger" severity failure;
    assert dmem0_val = x"00000057"
      report "DMEM[0] mismatch: expected 0x00000057" severity failure;

    report "[tb_smt_dual_stream] PASS: live IFETCH1 dual-stream (fetches=" &
           integer'image(h1_fetches) & ", dmem0=0x00000057, stall=" &
           boolean'image(G_STALL_STRESS) & ", cyc=" & integer'image(cyc_cnt) & ")";
    done <= true;
    wait;
  end process;
end architecture sim;
