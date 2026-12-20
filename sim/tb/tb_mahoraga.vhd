-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - GHDL (--std=08) Lockstep Trace-Dumping Testbench
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.mahoraga_pkg.all;

entity tb_mahoraga is
  generic (
    G_IMEM_FILE    : string  := "build/test_smoke.hex";
    G_DMEM_FILE    : string  := "";
    G_TRACE_FILE   : string  := "build/rtl_trace.txt";
    G_MAX_CYCLES   : natural := 2000;
    G_IMEM_ADDR_W  : natural := 10;
    G_STALL_STRESS : boolean := false;
    G_STALL_SEED   : natural := 16#ACE1#;
    G_ALU_LATENCY  : integer range 1 to 2 := 2;
    G_BUNDLE_W     : integer := 128;
    G_PRIV_EN      : boolean := false;
    G_MMU_EN       : boolean := false;
    G_TLB_ENTRIES  : integer := 16;
    G_CACHE_EN     : boolean := false;
    G_ICACHE_KB    : natural := 4;
    G_DCACHE_KB    : natural := 4;
    G_ATOMIC_EN    : boolean := false;
    G_BP_EN        : boolean := false;
    G_BTB_ENTRIES  : natural := 64;
    G_SMT_EN       : boolean := false;
    G_FAULT_PC     : natural := 16#7FFFFFFF#;
    G_IRQ_PC       : natural := 16#7FFFFFFF#
  );
end entity tb_mahoraga;

architecture sim of tb_mahoraga is
  constant CLK_PERIOD : time := 10 ns;

  signal clk        : std_logic := '0';
  signal rst        : std_logic := '1';
  signal imem_req   : imem_req_t;
  signal imem_rsp   : imem_rsp_t := (rdata => (others => '0'), ready => '1', err => '0');
  signal dmem_req   : dmem_req_arr_t;
  signal dmem_rsp   : dmem_rsp_arr_t := (others => (rdata => (others => '0'), ready => '1', err => '0'));
  signal halted     : std_logic;
  signal dbg_val    : std_logic;
  signal dbg_pc     : xlen_t;
  signal dbg_rf_we  : std_logic;
  signal dbg_rf_wa  : rf_idx_t;
  signal dbg_rf_wd  : xlen_t;
  signal dbg_flags  : flags_t;
  signal dbg_moves  : std_logic_vector(NUM_BUSES-1 downto 0);
  signal sim_done   : boolean := false;

  -- External memory + stall-injection signals (used when G_STALL_STRESS = true)
  signal imem_mem_req : imem_req_t;
  signal imem_mem_rsp : imem_rsp_t;
  signal dmem_mem_req : dmem_req_arr_t;
  signal dmem_mem_rsp : dmem_rsp_arr_t;
  signal ext_wcoll    : std_logic := '0';
  signal lfsr_reg     : unsigned(15 downto 0) := to_unsigned(G_STALL_SEED, 16);
  signal imem_rdy     : std_logic := '1';
  signal dmem_rdy     : std_logic_vector(0 to N_LSU-1) := (others => '1');
  signal dmem0_shadow : std_logic_vector(XLEN-1 downto 0) := (others => '0');
  signal last_rf_wd   : std_logic_vector(XLEN-1 downto 0) := (others => '0');
  signal last_rf_wa   : rf_idx_t := (others => '0');
  signal rf_write_cnt : natural := 0;
  signal tb_dmem_fault : std_logic := '0';
  signal tb_irq_timer  : std_logic := '0';
  signal fault_fired   : boolean := false;
  signal irq_fired     : boolean := false;
begin

  clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';

  -- Deterministic one-shot fault / timer IRQ stimulus (active only when G_PRIV_EN = true)
  tb_dmem_fault <= '1' when (G_PRIV_EN and not fault_fired and dbg_val = '1' and to_integer(unsigned(dbg_pc)) = G_FAULT_PC) else '0';
  tb_irq_timer  <= '1' when (G_PRIV_EN and not irq_fired and dbg_val = '1' and to_integer(unsigned(dbg_pc)) = G_IRQ_PC) else '0';

  p_priv_oneshot : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        fault_fired <= false;
        irq_fired   <= false;
      else
        if tb_dmem_fault = '1' then
          fault_fired <= true;
        end if;
        if tb_irq_timer = '1' then
          irq_fired <= true;
        end if;
      end if;
    end if;
  end process p_priv_oneshot;

  gen_no_stall : if not G_STALL_STRESS generate
    u_dut : entity work.mahoraga_top_min
      generic map (
        INT_IMEM_EN    => true,
        INT_DMEM_EN    => true,
        IMEM_ADDR_W    => G_IMEM_ADDR_W,
        DMEM_ADDR_W    => 12,
        IMEM_INIT_FILE => G_IMEM_FILE,
        DMEM_INIT_FILE => G_DMEM_FILE,
        G_ALU_LATENCY  => G_ALU_LATENCY,
        G_BUNDLE_W     => G_BUNDLE_W,
        G_PRIV_EN      => G_PRIV_EN,
        G_MMU_EN       => G_MMU_EN,
        G_TLB_ENTRIES  => G_TLB_ENTRIES,
        G_CACHE_EN     => G_CACHE_EN,
        G_ICACHE_KB    => G_ICACHE_KB,
        G_DCACHE_KB    => G_DCACHE_KB,
        G_ATOMIC_EN    => G_ATOMIC_EN,
        G_BP_EN        => G_BP_EN,
        G_BTB_ENTRIES  => G_BTB_ENTRIES,
        G_SMT_EN       => G_SMT_EN
      )
      port map (
        clk_i             => clk,
        rst_i             => rst,
        imem_req_o        => imem_req,
        dmem_req_o        => dmem_req,
        irq_timer_i       => tb_irq_timer,
        dmem_fault_i      => tb_dmem_fault,
        dmem_fault_addr_i => std_logic_vector(resize(unsigned'(x"DEAD0004"), XLEN)),
        halted_o    => halted,
        dbg_val_o   => dbg_val,
        dbg_pc_o    => dbg_pc,
        dbg_rf_we_o => dbg_rf_we,
        dbg_rf_wa_o => dbg_rf_wa,
        dbg_rf_wd_o => dbg_rf_wd,
        dbg_flags_o => dbg_flags,
        dbg_moves_o => dbg_moves
      );
  end generate gen_no_stall;

  gen_stall_stress : if G_STALL_STRESS generate
    -- Deterministic 16-bit Galois LFSR for pseudo-random IMEM/DMEM backpressure
    p_lfsr : process (clk)
      variable v_next : unsigned(15 downto 0);
    begin
      if rising_edge(clk) then
        if rst = '1' then
          lfsr_reg <= to_unsigned(G_STALL_SEED, 16);
        else
          v_next := lfsr_reg(0) & lfsr_reg(15 downto 1);
          if lfsr_reg(0) = '1' then
            v_next := v_next xor x"B400";
          end if;
          lfsr_reg <= v_next;
        end if;
      end if;
    end process p_lfsr;

    -- Inject independent & simultaneous IMEM/DMEM wait states
    imem_rdy <= '0' when (rst = '0' and (lfsr_reg(1 downto 0) = "00" or lfsr_reg(7 downto 6) = "00")) else '1';
    gen_dmem_rdy : for k in 0 to N_LSU-1 generate
      dmem_rdy(k) <= '0' when (rst = '0' and ((k = 0 and (lfsr_reg(3 downto 2) = "00" or lfsr_reg(7 downto 6) = "00")) or
                                              (k = 1 and lfsr_reg(5 downto 4) = "00"))) else '1';
    end generate gen_dmem_rdy;

    imem_mem_req.en   <= imem_req.en and imem_rdy;
    imem_mem_req.addr <= imem_req.addr;

    imem_rsp.rdata <= imem_mem_rsp.rdata;
    imem_rsp.ready <= imem_rdy;
    imem_rsp.err   <= imem_mem_rsp.err;

    gen_dmem_gate : for k in 0 to N_LSU-1 generate
      dmem_mem_req(k).en    <= dmem_req(k).en and dmem_rdy(k) and imem_rdy;
      dmem_mem_req(k).we    <= dmem_req(k).we and dmem_rdy(k) and imem_rdy;
      dmem_mem_req(k).wstrb <= dmem_req(k).wstrb;
      dmem_mem_req(k).addr  <= dmem_req(k).addr;
      dmem_mem_req(k).wdata <= dmem_req(k).wdata;

      dmem_rsp(k).rdata <= dmem_mem_rsp(k).rdata;
      dmem_rsp(k).ready <= dmem_rdy(k);
      dmem_rsp(k).err   <= dmem_mem_rsp(k).err;
    end generate gen_dmem_gate;

    u_imem_ext : entity work.mem_imem
      generic map (
        G_ADDR_W    => G_IMEM_ADDR_W,
        G_BUNDLE_W  => G_BUNDLE_W,
        G_INIT_FILE => G_IMEM_FILE
      )
      port map (
        clk_i => clk,
        req_i => imem_mem_req,
        rsp_o => imem_mem_rsp
      );

    u_dmem_ext : entity work.mem_dmem_tdp
      generic map (
        G_ADDR_W    => 12,
        G_INIT_FILE => G_DMEM_FILE
      )
      port map (
        clk_i   => clk,
        req_i   => dmem_mem_req,
        rsp_o   => dmem_mem_rsp,
        wcoll_o => ext_wcoll
      );

    u_dut : entity work.mahoraga_top_min
      generic map (
        INT_IMEM_EN => false,
        INT_DMEM_EN => false,
        IMEM_ADDR_W   => G_IMEM_ADDR_W,
        DMEM_ADDR_W   => 12,
        G_ALU_LATENCY => G_ALU_LATENCY,
        G_BUNDLE_W    => G_BUNDLE_W,
        G_PRIV_EN     => G_PRIV_EN,
        G_MMU_EN      => G_MMU_EN,
        G_TLB_ENTRIES => G_TLB_ENTRIES,
        G_CACHE_EN    => G_CACHE_EN,
        G_ICACHE_KB   => G_ICACHE_KB,
        G_DCACHE_KB   => G_DCACHE_KB,
        G_ATOMIC_EN   => G_ATOMIC_EN,
        G_BP_EN       => G_BP_EN,
        G_BTB_ENTRIES => G_BTB_ENTRIES,
        G_SMT_EN      => G_SMT_EN
      )
      port map (
        clk_i             => clk,
        rst_i             => rst,
        imem_req_o        => imem_req,
        imem_rsp_i        => imem_rsp,
        dmem_req_o        => dmem_req,
        dmem_rsp_i        => dmem_rsp,
        ext_wcoll_i       => ext_wcoll,
        irq_timer_i       => tb_irq_timer,
        dmem_fault_i      => tb_dmem_fault,
        dmem_fault_addr_i => std_logic_vector(resize(unsigned'(x"DEAD0004"), XLEN)),
        halted_o    => halted,
        dbg_val_o   => dbg_val,
        dbg_pc_o    => dbg_pc,
        dbg_rf_we_o => dbg_rf_we,
        dbg_rf_wa_o => dbg_rf_wa,
        dbg_rf_wd_o => dbg_rf_wd,
        dbg_flags_o => dbg_flags,
        dbg_moves_o => dbg_moves
      );
  end generate gen_stall_stress;

  -- Shadow tracker for DMEM[0] and RF writes (used for stall vs no-stall comparison)
  p_shadow : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        dmem0_shadow <= (others => '0');
        last_rf_wd   <= (others => '0');
        last_rf_wa   <= (others => '0');
        rf_write_cnt <= 0;
      elsif halted = '0' then
        if dbg_val = '1' and dbg_rf_we = '1' then
          last_rf_wd   <= dbg_rf_wd;
          last_rf_wa   <= dbg_rf_wa;
          rf_write_cnt <= rf_write_cnt + 1;
        end if;
        if dmem_req(0).en = '1' and dmem_req(0).we = '1' and
           dmem_req(0).addr = (dmem_req(0).addr'range => '0') and
           ((not G_STALL_STRESS) or (imem_rdy = '1' and dmem_rdy(0) = '1')) then
          for b in 0 to XLEN/8-1 loop
            if dmem_req(0).wstrb(b) = '1' then
              dmem0_shadow(b*8+7 downto b*8) <= dmem_req(0).wdata(b*8+7 downto b*8);
            end if;
          end loop;
        end if;
      end if;
    end if;
  end process p_shadow;

  process
    file f_trace : text open write_mode is G_TRACE_FILE;
    variable l   : line;
    variable cyc : natural := 0;
    variable wa_int : natural;
    variable mem_we0 : std_logic;
    variable mem_we1 : std_logic;
  begin
    rst <= '1';
    wait for CLK_PERIOD * 2;
    wait until falling_edge(clk);
    rst <= '0';

    while cyc < G_MAX_CYCLES loop
      wait until rising_edge(clk);
      if halted = '1' then
        exit;
      end if;

      wa_int  := to_integer(unsigned(dbg_rf_wa));
      mem_we0 := dmem_req(0).en and dmem_req(0).we;
      if N_LSU > 1 then
        mem_we1 := dmem_req(1).en and dmem_req(1).we;
      else
        mem_we1 := '0';
      end if;

      write(l, string'("CYC="));
      write(l, cyc);
      write(l, string'(" VAL="));
      write(l, std_logic'image(dbg_val)(2));
      write(l, string'(" PC="));
      hwrite(l, dbg_pc);
      write(l, string'(" MOVES="));
      hwrite(l, dbg_moves);
      write(l, string'(" RFWE="));
      write(l, std_logic'image(dbg_rf_we)(2));
      write(l, string'(" RFWA="));
      if wa_int < 10 then
        write(l, string'("0"));
      end if;
      write(l, wa_int);
      write(l, string'(" RFWD="));
      hwrite(l, dbg_rf_wd);
      write(l, string'(" FLG="));
      write(l, std_logic'image(dbg_flags.z)(2));
      write(l, std_logic'image(dbg_flags.c)(2));
      write(l, std_logic'image(dbg_flags.any_f)(2));
      write(l, std_logic'image(dbg_flags.all_f)(2));
      write(l, std_logic'image(dbg_flags.event)(2));
      write(l, string'(" MEMWE0="));
      write(l, std_logic'image(mem_we0)(2));
      write(l, string'(" MEMA0="));
      hwrite(l, dmem_req(0).addr);
      write(l, string'(" MEMD0="));
      hwrite(l, dmem_req(0).wdata);
      write(l, string'(" MEMWE1="));
      write(l, std_logic'image(mem_we1)(2));
      if N_LSU > 1 then
        write(l, string'(" MEMA1="));
        hwrite(l, dmem_req(1).addr);
        write(l, string'(" MEMD1="));
        hwrite(l, dmem_req(1).wdata);
      else
        write(l, string'(" MEMA1=00000000 MEMD1=00000000"));
      end if;
      writeline(f_trace, l);

      cyc := cyc + 1;
    end loop;

    file_close(f_trace);
    sim_done <= true;
    report "tb_mahoraga finished after " & integer'image(cyc) & " cycles (halted=" &
           std_logic'image(halted) & " dmem0=0x" & to_hstring(dmem0_shadow) &
           " rf_writes=" & integer'image(rf_write_cnt) &
           " last_rfwa=" & integer'image(to_integer(unsigned(last_rf_wa))) &
           " last_rfwd=0x" & to_hstring(last_rf_wd) & ")" severity note;
    wait;
  end process;

end architecture sim;
