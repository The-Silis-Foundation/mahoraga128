-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.6 - GHDL Lockstep Testbench for mahoraga_linux_soc
-- Models 1-cycle synchronous behavioral external RAM at 0x8000_0000+ (64 KiB
-- default for fast RTL sim) and logs UART 8250 TX bytes + syscon exit code.
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.mahoraga_pkg.all;

entity tb_mahoraga_linux_soc is
  generic (
    G_IMEM_FILE    : string  := "build/rv32ima_linux_emu.hex";
    G_DMEM_FILE    : string  := "";
    G_EXT_RAM_FILE : string  := "sw/linux/test_rv32ima_contract.hex";
    G_UART_FILE    : string  := "build/linux_soc_uart.txt";
    G_TRACE_FILE   : string  := "build/linux_soc_rtl.txt";
    G_MAX_CYCLES   : natural := 100000;
    G_IMEM_ADDR_W  : natural := 11;
    G_DMEM_ADDR_W  : natural := 12;
    G_EXT_WORDS    : natural := 16384;
    G_ALU_LATENCY  : integer range 1 to 2 := 1
  );
end entity tb_mahoraga_linux_soc;

architecture sim of tb_mahoraga_linux_soc is
  constant CLK_PERIOD : time := 10 ns;
  type ext_ram_t is array (0 to G_EXT_WORDS-1) of std_logic_vector(31 downto 0);

  impure function init_ext_ram(fname : string) return ext_ram_t is
    file f       : text;
    variable l   : line;
    variable ok  : boolean;
    variable mem : ext_ram_t := (others => (others => '0'));
    variable idx : natural := 0;
    variable w   : std_logic_vector(31 downto 0);
  begin
    if fname /= "" then
      file_open(f, fname, read_mode);
      while not endfile(f) and idx < G_EXT_WORDS loop
        readline(f, l);
        if l'length > 0 then
          hread(l, w, ok);
          if ok then
            mem(idx) := w;
            idx := idx + 1;
          end if;
        end if;
      end loop;
      file_close(f);
    end if;
    return mem;
  end function;

  signal clk          : std_logic := '0';
  signal rst          : std_logic := '1';
  signal ext_req      : dmem_req_t;
  signal ext_rsp      : dmem_rsp_t := (rdata => (others => '0'), ready => '1', err => '0');
  signal ext_ram      : ext_ram_t := init_ext_ram(G_EXT_RAM_FILE);
  signal ext_rdata_r  : xlen_t := (others => '0');
  signal uart_tx_val  : std_logic;
  signal uart_tx_data : std_logic_vector(7 downto 0);
  signal syscon_halt  : std_logic;
  signal syscon_code  : std_logic_vector(31 downto 0);
  signal irq_timer    : std_logic;
  signal halted       : std_logic;
  signal dbg_val      : std_logic;
  signal dbg_pc       : xlen_t;
  signal sim_done     : boolean := false;
begin

  clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';

  ext_rsp.rdata <= ext_rdata_r;
  ext_rsp.ready <= '1';
  ext_rsp.err   <= '0';

  -- Behavioral 1-cycle synchronous external RAM at 0x8000_0000+
  p_ext_ram : process (clk)
    variable idx : natural;
    variable w   : std_logic_vector(31 downto 0);
  begin
    if rising_edge(clk) then
      if ext_req.en = '1' then
        idx := to_integer(unsigned(ext_req.addr(15 downto 2))) mod G_EXT_WORDS;
        ext_rdata_r <= (others => '0');
        ext_rdata_r(31 downto 0) <= ext_ram(idx);
        if ext_req.we = '1' then
          w := ext_ram(idx);
          for b in 0 to 3 loop
            if ext_req.wstrb(b) = '1' then
              w(8*b+7 downto 8*b) := ext_req.wdata(8*b+7 downto 8*b);
            end if;
          end loop;
          ext_ram(idx) <= w;
        end if;
      end if;
    end if;
  end process p_ext_ram;

  u_dut : entity work.mahoraga_linux_soc
    generic map (
      IMEM_ADDR_W    => G_IMEM_ADDR_W,
      DMEM_ADDR_W    => G_DMEM_ADDR_W,
      IMEM_INIT_FILE => G_IMEM_FILE,
      DMEM_INIT_FILE => G_DMEM_FILE,
      G_ALU_LATENCY  => G_ALU_LATENCY
    )
    port map (
      clk_i          => clk,
      rst_i          => rst,
      ext_req_o      => ext_req,
      ext_rsp_i      => ext_rsp,
      uart_tx_val_o  => uart_tx_val,
      uart_tx_data_o => uart_tx_data,
      syscon_halt_o  => syscon_halt,
      syscon_code_o  => syscon_code,
      irq_timer_o    => irq_timer,
      halted_o       => halted,
      dbg_val_o      => dbg_val,
      dbg_pc_o       => dbg_pc
    );

  p_run : process
    file f_uart    : text open write_mode is G_UART_FILE;
    file f_trace   : text open write_mode is G_TRACE_FILE;
    variable lu    : line;
    variable lt    : line;
    variable cyc   : natural := 0;
    variable ch_i  : natural;
    variable uart_n: natural := 0;
  begin
    rst <= '1';
    for i in 0 to 2 loop
      wait until rising_edge(clk);
    end loop;
    wait for 1 ns;
    rst <= '0';

    while cyc < G_MAX_CYCLES loop
      write(lt, string'("CYC="));
      write(lt, cyc);
      write(lt, string'(" VAL="));
      write(lt, std_logic'image(dbg_val)(2));
      write(lt, string'(" PC="));
      hwrite(lt, dbg_pc);
      writeline(f_trace, lt);

      wait until rising_edge(clk);
      wait for 1 ns;

      if uart_tx_val = '1' then
        ch_i := to_integer(unsigned(uart_tx_data));
        uart_n := uart_n + 1;
        if ch_i = 10 then
          writeline(f_uart, lu);
        elsif ch_i >= 32 and ch_i < 127 then
          write(lu, character'val(ch_i));
        end if;
      end if;

      cyc := cyc + 1;
      if halted = '1' then
        exit;
      end if;
    end loop;

    if lu /= null and lu'length > 0 then
      writeline(f_uart, lu);
    end if;

    report "tb_mahoraga_linux_soc finished after " & integer'image(cyc) &
           " cycles (halted=" & std_logic'image(halted) &
           " syscon_halt=" & std_logic'image(syscon_halt) &
           " syscon_code=0x" & to_hstring(syscon_code) &
           " uart_bytes=" & integer'image(uart_n) & ")";
    sim_done <= true;
    wait;
  end process p_run;

end architecture sim;
