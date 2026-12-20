-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.6 - Minimal CLINT (Core-Local Interruptor)
-- 100% Vendor-Independent VHDL-2008
-- Matches standard mini-rv32ima memory map relative to CLINT base 0x1100_0000:
--   0x4000 : mtimecmp[31:0]
--   0x4004 : mtimecmp[63:32]
--   0xBFF8 : mtime[31:0]
--   0xBFFC : mtime[63:32]
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity clint is
  generic (
    G_MTIME_DIV : natural := 1
  );
  port (
    clk_i       : in  std_logic;
    rst_i       : in  std_logic;
    req_i       : in  dmem_req_t;
    rsp_o       : out dmem_rsp_t;
    irq_timer_o : out std_logic
  );
end entity clint;

architecture rtl of clint is
  signal mtime_reg    : unsigned(63 downto 0) := (others => '0');
  signal mtimecmp_reg : unsigned(63 downto 0) := (others => '1');
  signal div_cnt_reg  : natural range 0 to G_MTIME_DIV - 1 := 0;
  signal rdata_reg    : xlen_t := (others => '0');
begin

  irq_timer_o <= '1' when mtime_reg >= mtimecmp_reg else '0';

  rsp_o.rdata <= rdata_reg;
  rsp_o.ready <= '1';
  rsp_o.err   <= '0';

  process (clk_i)
    variable off : unsigned(15 downto 0);
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        mtime_reg    <= (others => '0');
        mtimecmp_reg <= (others => '1');
        div_cnt_reg  <= 0;
        rdata_reg    <= (others => '0');
      else
        if div_cnt_reg = G_MTIME_DIV - 1 then
          div_cnt_reg <= 0;
          mtime_reg   <= mtime_reg + 1;
        else
          div_cnt_reg <= div_cnt_reg + 1;
        end if;
        if req_i.en = '1' then
          off := unsigned(req_i.addr(15 downto 0));
          if req_i.we = '1' then
            case off is
              when x"4000" => mtimecmp_reg(31 downto 0)  <= unsigned(req_i.wdata(31 downto 0));
              when x"4004" => mtimecmp_reg(63 downto 32) <= unsigned(req_i.wdata(31 downto 0));
              when x"BFF8" => mtime_reg(31 downto 0)     <= unsigned(req_i.wdata(31 downto 0));
              when x"BFFC" => mtime_reg(63 downto 32)    <= unsigned(req_i.wdata(31 downto 0));
              when others  => null;
            end case;
          else
            rdata_reg <= (others => '0');
            case off is
              when x"4000" => rdata_reg(31 downto 0) <= std_logic_vector(mtimecmp_reg(31 downto 0));
              when x"4004" => rdata_reg(31 downto 0) <= std_logic_vector(mtimecmp_reg(63 downto 32));
              when x"BFF8" => rdata_reg(31 downto 0) <= std_logic_vector(mtime_reg(31 downto 0));
              when x"BFFC" => rdata_reg(31 downto 0) <= std_logic_vector(mtime_reg(63 downto 32));
              when others  => rdata_reg <= (others => '0');
            end case;
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
