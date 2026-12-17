-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Shared Register File (64 x XLEN, 4R/1W + Packed RF_IND + Sink)
-- 100% Vendor-Independent VHDL-2008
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
    -- Packed 5-bit-per-port indirect offset latch (from transport bus DST_RF_IND)
    ind_we_i      : in  std_logic;
    ind_wdata_i   : in  xlen_t;
    -- Runtime configurable write/zero-read sink (from CSR_RF_SINK)
    sink_en_i     : in  std_logic := '0';
    sink_idx_i    : in  rf_idx_t  := (others => '0');
    -- Read ports (combinational LUTRAM-friendly read)
    raddr_i       : in  rf_idx_arr_t(0 to G_READ_PORTS-1);
    rind_i        : in  std_logic_vector(0 to G_READ_PORTS-1);
    rdata_o       : out xlen_arr_t(0 to G_READ_PORTS-1);
    -- Write ports (synchronous write)
    we_i          : in  std_logic_vector(0 to G_WRITE_PORTS-1);
    waddr_i       : in  rf_idx_arr_t(0 to G_WRITE_PORTS-1);
    wind_i        : in  std_logic_vector(0 to G_WRITE_PORTS-1);
    wdata_i       : in  xlen_arr_t(0 to G_WRITE_PORTS-1);
    -- Trace / debug visibility of effective write address
    eff_waddr_o   : out rf_idx_arr_t(0 to G_WRITE_PORTS-1)
  );
end entity rf_shared;

architecture rtl of rf_shared is
  type rf_mem_t is array (0 to G_NUM_REGS-1) of xlen_t;
  signal rf_mem      : rf_mem_t := (others => (others => '0'));
  -- Packed 25-bit indirect offset register:
  -- [4:0]=RFW0, [9:5]=RFR0, [14:10]=RFR1, [19:15]=RFR2, [24:20]=RFR3
  signal ind_vec_reg : std_logic_vector(24 downto 0) := (others => '0');

  function calc_eff_addr(
    base      : rf_idx_t;
    ind       : std_logic;
    port_off  : std_logic_vector(4 downto 0)
  ) return rf_idx_t is
  begin
    if G_INDIRECT_EN and ind = '1' then
      return std_logic_vector(unsigned(base) + resize(unsigned(port_off), RF_ADDR_W));
    else
      return base;
    end if;
  end function;
begin

  -- Combinational reads (with effective indirect addressing & CSR_RF_SINK zero-read)
  gen_read : for p in 0 to G_READ_PORTS-1 generate
    signal eff_raddr : rf_idx_t;
    signal r_off     : std_logic_vector(4 downto 0);
  begin
    r_off     <= ind_vec_reg((p + 1) * 5 + 4 downto (p + 1) * 5) when p < 4 else (others => '0');
    eff_raddr <= calc_eff_addr(raddr_i(p), rind_i(p), r_off);
    rdata_o(p) <= (others => '0') when (sink_en_i = '1' and eff_raddr = sink_idx_i)
                  else rf_mem(to_integer(unsigned(eff_raddr)));
  end generate gen_read;

  -- Effective write addresses & synchronous write
  gen_waddr : for p in 0 to G_WRITE_PORTS-1 generate
    eff_waddr_o(p) <= calc_eff_addr(waddr_i(p), wind_i(p), ind_vec_reg(4 downto 0));
  end generate gen_waddr;

  -- Control/indirect offset register (with synchronous reset)
  process (clk_i)
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        ind_vec_reg <= (others => '0');
      elsif G_INDIRECT_EN and ind_we_i = '1' then
        ind_vec_reg <= ind_wdata_i(24 downto 0);
      end if;
    end if;
  end process;

  -- Reset-free synchronous RAM write so Vivado/Yosys infer distributed LUTRAM
  process (clk_i)
    variable v_waddr : rf_idx_t;
    variable v_idx   : natural;
  begin
    if rising_edge(clk_i) then
      for p in 0 to G_WRITE_PORTS-1 loop
        if we_i(p) = '1' then
          v_waddr := calc_eff_addr(waddr_i(p), wind_i(p), ind_vec_reg(4 downto 0));
          v_idx   := to_integer(unsigned(v_waddr));
          if (G_SINK_IDX < 0 or v_idx /= G_SINK_IDX) and
             (sink_en_i = '0' or v_waddr /= sink_idx_i) then
            rf_mem(v_idx) <= wdata_i(p);
          end if;
        end if;
      end loop;
    end if;
  end process;

end architecture rtl;
