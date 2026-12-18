-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.5 - Split Dual-Bank Shared Register File (RF_A + RF_B)
-- RF_A (r0..r31):  2R/1W (RFR0, RFR1, RFW0) with optional RF_INDIRECT_EN
-- RF_B (r32..r63): 2R/1W (RFR2, RFR3, RFW1) direct-only (zero indirect adders)
-- 100% Vendor-Independent VHDL-2008 (Distributed LUTRAM friendly)
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity rf_shared is
  generic (
    G_NUM_REGS    : natural := RF_NUM_REGS;
    G_READ_PORTS  : natural := RF_READ_PORTS;
    G_WRITE_PORTS : natural := RF_WRITE_PORTS;
    G_INDIRECT_EN : boolean := RF_INDIRECT_EN;
    G_SINK_IDX    : integer := RF_SINK_IDX
  );
  port (
    clk_i         : in  std_logic;
    rst_i         : in  std_logic;
    -- Packed 5-bit-per-port indirect offset latch for RF_A (from DST_RF_IND)
    ind_we_i      : in  std_logic;
    ind_wdata_i   : in  xlen_t;
    -- Runtime configurable write/zero-read sink (from CSR_RF_SINK)
    sink_en_i     : in  std_logic := '0';
    sink_idx_i    : in  rf_idx_t  := (others => '0');
    -- Read ports (combinational LUTRAM read: 0..1 -> RF_A, 2..3 -> RF_B)
    raddr_i       : in  rf_idx_arr_t(0 to G_READ_PORTS-1);
    rind_i        : in  std_logic_vector(0 to G_READ_PORTS-1);
    rdata_o       : out xlen_arr_t(0 to G_READ_PORTS-1);
    -- Write ports (synchronous write: 0 -> RFW0/RF_A, 1 -> RFW1/RF_B)
    we_i          : in  std_logic_vector(0 to G_WRITE_PORTS-1);
    waddr_i       : in  rf_idx_arr_t(0 to G_WRITE_PORTS-1);
    wind_i        : in  std_logic_vector(0 to G_WRITE_PORTS-1);
    wdata_i       : in  xlen_arr_t(0 to G_WRITE_PORTS-1);
    -- Trace / debug visibility of effective write address (6-bit global 0..63)
    eff_waddr_o   : out rf_idx_arr_t(0 to G_WRITE_PORTS-1)
  );
end entity rf_shared;

architecture rtl of rf_shared is
  constant BANK_REGS : natural := G_NUM_REGS / 2;
  subtype bank_idx_t is std_logic_vector(4 downto 0);
  type rf_bank_t is array (0 to BANK_REGS-1) of xlen_t;

  signal rf_bank_a : rf_bank_t := (others => (others => '0')); -- r0..r31
  signal rf_bank_b : rf_bank_t := (others => (others => '0')); -- r32..r63

  -- Packed 15-bit indirect offset register for RF_A:
  -- [4:0]=RFW0, [9:5]=RFR0, [14:10]=RFR1
  signal ind_vec_reg : std_logic_vector(14 downto 0) := (others => '0');

  function calc_eff_bank_a(
    base     : bank_idx_t;
    ind      : std_logic;
    port_off : std_logic_vector(4 downto 0)
  ) return bank_idx_t is
  begin
    if G_INDIRECT_EN and ind = '1' then
      return std_logic_vector(unsigned(base) + unsigned(port_off));
    else
      return base;
    end if;
  end function;
begin

  -- Bank A Reads (RFR0, RFR1 -> r0..r31)
  gen_read_a : for p in 0 to 1 generate
    signal eff_ra : bank_idx_t;
    signal r_off  : std_logic_vector(4 downto 0);
  begin
    r_off  <= ind_vec_reg((p + 1) * 5 + 4 downto (p + 1) * 5);
    eff_ra <= calc_eff_bank_a(raddr_i(p)(4 downto 0), rind_i(p), r_off);
    rdata_o(p) <= (others => '0') when (sink_en_i = '1' and sink_idx_i(5) = '0' and eff_ra = sink_idx_i(4 downto 0))
                  else rf_bank_a(to_integer(unsigned(eff_ra)));
  end generate gen_read_a;

  -- Bank B Reads (RFR2, RFR3 -> r32..r63, direct-only, zero indirect adders)
  gen_read_b : for p in 2 to G_READ_PORTS-1 generate
    signal eff_rb : bank_idx_t;
  begin
    eff_rb <= raddr_i(p)(4 downto 0);
    rdata_o(p) <= (others => '0') when (sink_en_i = '1' and sink_idx_i(5) = '1' and eff_rb = sink_idx_i(4 downto 0))
                  else rf_bank_b(to_integer(unsigned(eff_rb)));
  end generate gen_read_b;

  -- Effective global write addresses
  eff_waddr_o(0) <= '0' & calc_eff_bank_a(waddr_i(0)(4 downto 0), wind_i(0), ind_vec_reg(4 downto 0));
  gen_eff_wb : if G_WRITE_PORTS > 1 generate
    eff_waddr_o(1) <= '1' & waddr_i(1)(4 downto 0);
  end generate gen_eff_wb;

  -- Indirect offset register (with synchronous reset)
  process (clk_i)
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        ind_vec_reg <= (others => '0');
      elsif G_INDIRECT_EN and ind_we_i = '1' then
        ind_vec_reg <= ind_wdata_i(14 downto 0);
      end if;
    end if;
  end process;

  -- Bank A Write (RFW0 -> r0..r31, reset-free for LUTRAM inference)
  process (clk_i)
    variable v_wa  : bank_idx_t;
    variable v_idx : natural;
  begin
    if rising_edge(clk_i) then
      if we_i(0) = '1' then
        v_wa  := calc_eff_bank_a(waddr_i(0)(4 downto 0), wind_i(0), ind_vec_reg(4 downto 0));
        v_idx := to_integer(unsigned(v_wa));
        if (G_SINK_IDX < 0 or v_idx /= G_SINK_IDX) and
           (sink_en_i = '0' or sink_idx_i(5) /= '0' or v_wa /= sink_idx_i(4 downto 0)) then
          rf_bank_a(v_idx) <= wdata_i(0);
        end if;
      end if;
    end if;
  end process;

  -- Bank B Write (RFW1 -> r32..r63, reset-free for LUTRAM inference)
  gen_write_b : if G_WRITE_PORTS > 1 generate
    process (clk_i)
      variable v_wb  : bank_idx_t;
      variable v_idx : natural;
    begin
      if rising_edge(clk_i) then
        if we_i(1) = '1' then
          v_wb  := waddr_i(1)(4 downto 0);
          v_idx := to_integer(unsigned(v_wb));
          if (G_SINK_IDX < 0 or (32 + v_idx) /= G_SINK_IDX) and
             (sink_en_i = '0' or sink_idx_i(5) /= '1' or v_wb /= sink_idx_i(4 downto 0)) then
            rf_bank_b(v_idx) <= wdata_i(1);
          end if;
        end if;
      end if;
    end process;
  end generate gen_write_b;

end architecture rtl;
