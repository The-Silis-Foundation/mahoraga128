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
    G_IMEM_FILE  : string  := "build/test_smoke.hex";
    G_DMEM_FILE  : string  := "";
    G_TRACE_FILE : string  := "build/rtl_trace.txt";
    G_MAX_CYCLES : natural := 2000;
    G_IMEM_ADDR_W : natural := 10
  );
end entity tb_mahoraga;

architecture sim of tb_mahoraga is
  constant CLK_PERIOD : time := 10 ns;

  signal clk        : std_logic := '0';
  signal rst        : std_logic := '1';
  signal imem_req   : imem_req_t;
  signal dmem_req   : dmem_req_arr_t;
  signal halted     : std_logic;
  signal dbg_val    : std_logic;
  signal dbg_pc     : xlen_t;
  signal dbg_rf_we  : std_logic;
  signal dbg_rf_wa  : rf_idx_t;
  signal dbg_rf_wd  : xlen_t;
  signal dbg_flags  : flags_t;
  signal dbg_moves  : std_logic_vector(NUM_BUSES-1 downto 0);
  signal sim_done   : boolean := false;
begin

  clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';

  u_dut : entity work.mahoraga_top_min
    generic map (
      INT_IMEM_EN    => true,
      INT_DMEM_EN    => true,
      IMEM_ADDR_W    => G_IMEM_ADDR_W,
      DMEM_ADDR_W    => 12,
      IMEM_INIT_FILE => G_IMEM_FILE,
      DMEM_INIT_FILE => G_DMEM_FILE
    )
    port map (
      clk_i       => clk,
      rst_i       => rst,
      imem_req_o  => imem_req,
      dmem_req_o  => dmem_req,
      halted_o    => halted,
      dbg_val_o   => dbg_val,
      dbg_pc_o    => dbg_pc,
      dbg_rf_we_o => dbg_rf_we,
      dbg_rf_wa_o => dbg_rf_wa,
      dbg_rf_wd_o => dbg_rf_wd,
      dbg_flags_o => dbg_flags,
      dbg_moves_o => dbg_moves
    );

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
           std_logic'image(halted) & ")" severity note;
    wait;
  end process;

end architecture sim;
