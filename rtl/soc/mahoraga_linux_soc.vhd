-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.6 - Linux-Capable SoC Wrapper (mini-rv32ima Memory Map)
-- 100% Vendor-Independent VHDL-2008
--   0x0000_0000 - internal BRAM (emulator scratch / decoded-block cache)
--   0x1000_0000 - 8250/16550 UART (THR/RBR, LSR)
--   0x1100_0000 - CLINT (mtime, mtimecmp -> irq_timer)
--   0x1110_0000 - Syscon (write 0x5555 = poweroff, 0x7777 = reboot)
--   0x8000_0000+ - External RAM port (behavioral 64 MB RAM or DDR2 MIG)
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity mahoraga_linux_soc is
  generic (
    IMEM_ADDR_W      : natural := 11; -- 2048 bundles (32 KiB)
    DMEM_ADDR_W      : natural := 12; -- 4096 words (16 KiB)
    IMEM_INIT_FILE   : string  := "";
    DMEM_INIT_FILE   : string  := "";
    G_FU_DIV_EN      : boolean := FU_DIV_EN;
    G_RF_INDIRECT_EN : boolean := RF_INDIRECT_EN;
    G_SWAR_NIBBLE_EN : boolean := SWAR_NIBBLE_EN;
    G_ALU_LATENCY    : integer range 1 to 2 := 1;
    G_PRIV_EN        : boolean := false;
    G_MMU_EN         : boolean := false;
    G_TLB_ENTRIES    : integer := 16;
    G_MTIME_DIV      : natural := 1
  );
  port (
    clk_i          : in  std_logic;
    rst_i          : in  std_logic;
    -- External RAM port (0x8000_0000+)
    ext_req_o      : out dmem_req_t;
    ext_rsp_i      : in  dmem_rsp_t := (rdata => (others => '0'), ready => '1', err => '0');
    -- 8250 UART console interface
    uart_rx_val_i  : in  std_logic := '0';
    uart_rx_data_i : in  std_logic_vector(7 downto 0) := (others => '0');
    uart_tx_val_o  : out std_logic;
    uart_tx_data_o : out std_logic_vector(7 downto 0);
    -- Syscon & Status
    syscon_halt_o  : out std_logic;
    syscon_code_o  : out std_logic_vector(31 downto 0);
    irq_timer_o    : out std_logic;
    halted_o       : out std_logic;
    dbg_val_o      : out std_logic;
    dbg_pc_o       : out xlen_t
  );
end entity mahoraga_linux_soc;

architecture rtl of mahoraga_linux_soc is
  signal imem_req      : imem_req_t;
  signal imem_rsp      : imem_rsp_t;
  signal core_dmem_req : dmem_req_arr_t;
  signal core_dmem_rsp : dmem_rsp_arr_t;

  signal bram_req      : dmem_req_arr_t;
  signal bram_rsp      : dmem_rsp_arr_t;
  signal bram_wcoll    : std_logic := '0';

  signal uart_req      : dmem_req_t;
  signal uart_rsp      : dmem_rsp_t;
  signal clint_req     : dmem_req_t;
  signal clint_rsp     : dmem_rsp_t;
  signal clint_irq     : std_logic := '0';

  signal sel_uart      : std_logic;
  signal sel_clint     : std_logic;
  signal sel_syscon    : std_logic;
  signal sel_ext       : std_logic;
  signal sel_uart_q    : std_logic := '0';
  signal sel_clint_q   : std_logic := '0';
  signal sel_syscon_q  : std_logic := '0';
  signal sel_ext_q     : std_logic := '0';

  signal syscon_halt_r : std_logic := '0';
  signal syscon_code_r : std_logic_vector(31 downto 0) := (others => '0');

  signal dbg_rf_we     : std_logic;
  signal dbg_rf_wa     : rf_idx_t;
  signal dbg_rf_wd     : xlen_t;
  signal dbg_flags     : flags_t;
  signal dbg_moves     : std_logic_vector(NUM_BUSES-1 downto 0);
  signal core_halted   : std_logic;

  constant IDLE_REQ : dmem_req_t := (en => '0', we => '0', wstrb => (others => '0'),
                                     addr => (others => '0'), wdata => (others => '0'));
begin

  -- Address decode on LSU0 port (MMIO & external RAM); LSU1 connects to BRAM
  sel_uart   <= '1' when core_dmem_req(0).en = '1' and core_dmem_req(0).addr(31 downto 12) = x"10000" else '0';
  sel_clint  <= '1' when core_dmem_req(0).en = '1' and core_dmem_req(0).addr(31 downto 16) = x"1100"  else '0';
  sel_syscon <= '1' when core_dmem_req(0).en = '1' and core_dmem_req(0).addr(31 downto 12) = x"11100" else '0';
  sel_ext    <= '1' when core_dmem_req(0).en = '1' and core_dmem_req(0).addr(31) = '1'                else '0';

  uart_req   <= core_dmem_req(0) when sel_uart = '1'  else IDLE_REQ;
  clint_req  <= core_dmem_req(0) when sel_clint = '1' else IDLE_REQ;
  ext_req_o  <= core_dmem_req(0) when sel_ext = '1'   else IDLE_REQ;

  bram_req(0) <= core_dmem_req(0) when (sel_uart = '0' and sel_clint = '0' and sel_syscon = '0' and sel_ext = '0') else IDLE_REQ;
  gen_bram_other : for i in 1 to N_LSU-1 generate
    bram_req(i) <= core_dmem_req(i);
    core_dmem_rsp(i) <= bram_rsp(i);
  end generate gen_bram_other;

  -- Register previous-cycle target select for 1-cycle synchronous read mux
  process (clk_i)
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        sel_uart_q    <= '0';
        sel_clint_q   <= '0';
        sel_syscon_q  <= '0';
        sel_ext_q     <= '0';
        syscon_halt_r <= '0';
        syscon_code_r <= (others => '0');
      else
        if core_dmem_req(0).en = '1' then
          sel_uart_q   <= sel_uart;
          sel_clint_q  <= sel_clint;
          sel_syscon_q <= sel_syscon;
          sel_ext_q    <= sel_ext;
        end if;
        if sel_syscon = '1' and core_dmem_req(0).we = '1' then
          syscon_code_r <= core_dmem_req(0).wdata(31 downto 0);
          if core_dmem_req(0).wdata(15 downto 0) = x"5555" or
             core_dmem_req(0).wdata(15 downto 0) = x"7777" then
            syscon_halt_r <= '1';
          end if;
        end if;
      end if;
    end if;
  end process;

  core_dmem_rsp(0).rdata <= uart_rsp.rdata  when sel_uart_q = '1' else
                            clint_rsp.rdata when sel_clint_q = '1' else
                            (others => '0') when sel_syscon_q = '1' else
                            ext_rsp_i.rdata when sel_ext_q = '1' else
                            bram_rsp(0).rdata;
  core_dmem_rsp(0).ready <= ext_rsp_i.ready when sel_ext = '1' else '1';
  core_dmem_rsp(0).err   <= ext_rsp_i.err   when sel_ext_q = '1' else '0';

  syscon_halt_o <= syscon_halt_r;
  syscon_code_o <= syscon_code_r;
  irq_timer_o   <= clint_irq;
  halted_o      <= core_halted or syscon_halt_r;

  u_imem : entity work.mem_imem
    generic map (
      G_ADDR_W    => IMEM_ADDR_W,
      G_INIT_FILE => IMEM_INIT_FILE
    )
    port map (
      clk_i => clk_i,
      req_i => imem_req,
      rsp_o => imem_rsp
    );

  u_dmem : entity work.mem_dmem_tdp
    generic map (
      G_ADDR_W    => DMEM_ADDR_W,
      G_INIT_FILE => DMEM_INIT_FILE
    )
    port map (
      clk_i   => clk_i,
      req_i   => bram_req,
      rsp_o   => bram_rsp,
      wcoll_o => bram_wcoll
    );

  u_uart : entity work.uart_8250
    port map (
      clk_i      => clk_i,
      rst_i      => rst_i,
      req_i      => uart_req,
      rsp_o      => uart_rsp,
      rx_valid_i => uart_rx_val_i,
      rx_data_i  => uart_rx_data_i,
      tx_valid_o => uart_tx_val_o,
      tx_data_o  => uart_tx_data_o
    );

  u_clint : entity work.clint
    generic map (
      G_MTIME_DIV => G_MTIME_DIV
    )
    port map (
      clk_i       => clk_i,
      rst_i       => rst_i,
      req_i       => clint_req,
      rsp_o       => clint_rsp,
      irq_timer_o => clint_irq
    );

  u_core : entity work.mahoraga_core
    generic map (
      G_FU_DIV_EN      => G_FU_DIV_EN,
      G_RF_INDIRECT_EN => G_RF_INDIRECT_EN,
      G_SWAR_NIBBLE_EN => G_SWAR_NIBBLE_EN,
      G_ALU_LATENCY    => G_ALU_LATENCY,
      G_PRIV_EN        => G_PRIV_EN,
      G_MMU_EN         => G_MMU_EN,
      G_TLB_ENTRIES    => G_TLB_ENTRIES
    )
    port map (
      clk_i       => clk_i,
      rst_i       => rst_i,
      imem_req_o  => imem_req,
      imem_rsp_i  => imem_rsp,
      dmem_req_o  => core_dmem_req,
      dmem_rsp_i  => core_dmem_rsp,
      lsu_wcoll_i => bram_wcoll,
      irq_timer_i => clint_irq,
      halted_o    => core_halted,
      dbg_val_o   => dbg_val_o,
      dbg_pc_o    => dbg_pc_o,
      dbg_rf_we_o => dbg_rf_we,
      dbg_rf_wa_o => dbg_rf_wa,
      dbg_rf_wd_o => dbg_rf_wd,
      dbg_flags_o => dbg_flags,
      dbg_moves_o => dbg_moves
    );

end architecture rtl;
