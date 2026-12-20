-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.6 - Minimal 8250/16550 UART Peripheral (Linux Serial Console)
-- 100% Vendor-Independent VHDL-2008
-- Registers relative to base 0x1000_0000:
--   0x00 : THR (write) / RBR (read)
--   0x05 : LSR (bit 0 = RX ready, bit 5 = THRE, bit 6 = TEMT)
-- Supports word-aligned reads/writes with byte-lane selection via wstrb/addr.
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity uart_8250 is
  port (
    clk_i      : in  std_logic;
    rst_i      : in  std_logic;
    req_i      : in  dmem_req_t;
    rsp_o      : out dmem_rsp_t;
    -- Optional RX input byte interface (tie rx_valid_i='0' if unused)
    rx_valid_i : in  std_logic := '0';
    rx_data_i  : in  std_logic_vector(7 downto 0) := (others => '0');
    -- TX byte strobe output (for testbench console capture or board UART TX)
    tx_valid_o : out std_logic;
    tx_data_o  : out std_logic_vector(7 downto 0)
  );
end entity uart_8250;

architecture rtl of uart_8250 is
  signal rdata_reg   : xlen_t := (others => '0');
  signal tx_val_reg  : std_logic := '0';
  signal tx_data_reg : std_logic_vector(7 downto 0) := (others => '0');
  signal rx_rdy_reg  : std_logic := '0';
  signal rx_buf_reg  : std_logic_vector(7 downto 0) := (others => '0');
begin

  rsp_o.rdata <= rdata_reg;
  rsp_o.ready <= '1';
  rsp_o.err   <= '0';
  tx_valid_o  <= tx_val_reg;
  tx_data_o   <= tx_data_reg;

  process (clk_i)
    variable off : std_logic_vector(2 downto 0);
    variable lsr : std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk_i) then
      tx_val_reg <= '0';
      if rst_i = '1' then
        rdata_reg   <= (others => '0');
        tx_data_reg <= (others => '0');
        rx_rdy_reg  <= '0';
        rx_buf_reg  <= (others => '0');
      else
        if rx_valid_i = '1' then
          rx_buf_reg <= rx_data_i;
          rx_rdy_reg <= '1';
        end if;

        if req_i.en = '1' then
          off := req_i.addr(2 downto 0);
          lsr := "0110000" & rx_rdy_reg; -- TEMT=1, THRE=1, DR=rx_rdy
          if req_i.we = '1' then
            if off = "000" and req_i.wstrb(0) = '1' then
              tx_data_reg <= req_i.wdata(7 downto 0);
              tx_val_reg  <= '1';
            end if;
          else
            rdata_reg <= (others => '0');
            if off = "000" then
              rdata_reg(7 downto 0) <= rx_buf_reg;
              rx_rdy_reg <= '0';
            elsif off = "101" then
              -- LD_BU at 0x1000_0005 selects byte lane 1 (addr[1:0]="01") in fu_lsu
              rdata_reg(15 downto 8) <= lsr;
              rdata_reg(7 downto 0)  <= lsr;
            elsif off = "100" then
              -- Word-aligned read at 0x1000_0004 puts LSR in byte lane 1
              rdata_reg(15 downto 8) <= lsr;
            end if;
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
