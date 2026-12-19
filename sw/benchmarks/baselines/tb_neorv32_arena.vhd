-- SPDX-License-Identifier: Apache-2.0
-- NEORV32 / GEMMrv32 Arena Testbench (1-cycle internal IMEM/DMEM + XBUS logger)
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

library neorv32;
use neorv32.neorv32_package.all;

entity tb_neorv32_arena is
  generic (
    G_CFS_EN : boolean := false;
    G_TAG    : string  := "NEORV32"
  );
end entity;

architecture sim of tb_neorv32_arena is
  signal clk      : std_ulogic := '0';
  signal rstn     : std_ulogic := '0';
  signal sim_done : boolean := false;

  signal xbus_adr : std_ulogic_vector(31 downto 0);
  signal xbus_dat_o : std_ulogic_vector(31 downto 0);
  signal xbus_dat_i : std_ulogic_vector(31 downto 0) := (others => '0');
  signal xbus_we  : std_ulogic;
  signal xbus_sel : std_ulogic_vector(3 downto 0);
  signal xbus_stb : std_ulogic;
  signal xbus_cyc : std_ulogic;
  signal xbus_ack : std_ulogic := '0';
  signal xbus_err : std_ulogic := '0';

  type pkt_t is array (0 to 2) of std_ulogic_vector(31 downto 0);
  signal pkt     : pkt_t := (others => (others => '0'));
  signal pkt_idx : natural range 0 to 2 := 0;
begin

  clk <= not clk after 5 ns when not sim_done else '0';

  process
  begin
    rstn <= '0';
    wait for 50 ns;
    rstn <= '1';
    wait;
  end process;

  u_dut : entity neorv32.neorv32_top
    generic map (
      CLOCK_FREQUENCY     => 100000000,
      BOOT_MODE_SELECT    => 2,
      IMEM_EN             => true,
      IMEM_SIZE           => 32768,
      DMEM_EN             => true,
      DMEM_SIZE           => 32768,
      RISCV_ISA_M         => true,
      RISCV_ISA_Zicntr    => true,
      CPU_FAST_MUL_EN     => true,
      CPU_FAST_MUL_REGS   => 1,
      IO_CFS_EN           => G_CFS_EN,
      XBUS_EN             => true
    )
    port map (
      clk_i      => clk,
      rstn_i     => rstn,
      xbus_adr_o => xbus_adr,
      xbus_dat_o => xbus_dat_o,
      xbus_dat_i => xbus_dat_i,
      xbus_we_o  => xbus_we,
      xbus_sel_o => xbus_sel,
      xbus_stb_o => xbus_stb,
      xbus_cyc_o => xbus_cyc,
      xbus_ack_i => xbus_ack,
      xbus_err_i => xbus_err
    );

  process (clk)
    variable l : line;
  begin
    if rising_edge(clk) then
      xbus_ack <= '0';
      if rstn = '1' and xbus_cyc = '1' and xbus_stb = '1' and xbus_ack = '0' then
        xbus_ack <= '1';
        if xbus_we = '1' then
          if xbus_adr = x"90000000" then
            pkt(pkt_idx) <= xbus_dat_o;
            if pkt_idx = 2 then
              write(l, G_TAG & "_RESULT id=");
              write(l, to_integer(unsigned(pkt(0))));
              write(l, string'(" cycles="));
              write(l, to_integer(unsigned(pkt(1))));
              write(l, string'(" checksum=0x"));
              hwrite(l, std_logic_vector(xbus_dat_o));
              writeline(output, l);
              pkt_idx <= 0;
            else
              pkt_idx <= pkt_idx + 1;
            end if;
          elsif xbus_adr = x"90000004" then
            report G_TAG & "_DONE" severity note;
            sim_done <= true;
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture;
