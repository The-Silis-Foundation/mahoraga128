-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Default 128-Bit Synchronous Instruction RAM (Vendor-Agnostic)
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.mahoraga_pkg.all;

entity mem_imem is
  generic (
    G_ADDR_W    : natural := 10; -- 2^10 = 1024 bundles
    G_BUNDLE_W  : natural := 128; -- 64 or 128 bits per bundle
    G_INIT_FILE : string  := ""
  );
  port (
    clk_i : in  std_logic;
    req_i : in  imem_req_t;
    rsp_o : out imem_rsp_t
  );
end entity mem_imem;

architecture rtl of mem_imem is
  constant DEPTH : natural := 2 ** G_ADDR_W;
  type ram_t is array (0 to DEPTH-1) of inst_t;

  impure function init_ram(fname : string) return ram_t is
    file f          : text;
    variable l      : line;
    variable ok     : boolean;
    variable ram_v  : ram_t := (others => (others => '0'));
    variable idx    : natural := 0;
    variable word_v  : inst_t;
    variable word64  : std_logic_vector(63 downto 0);
  begin
    if fname /= "" then
      file_open(f, fname, read_mode);
      while not endfile(f) and idx < DEPTH loop
        readline(f, l);
        if l'length > 0 then
          if G_BUNDLE_W = 64 then
            hread(l, word64, ok);
            if ok then
              ram_v(idx) := (others => '0');
              ram_v(idx)(63 downto 0) := word64;
              idx := idx + 1;
            end if;
          else
            hread(l, word_v, ok);
            if ok then
              ram_v(idx) := word_v;
              idx := idx + 1;
            end if;
          end if;
        end if;
      end loop;
      file_close(f);
    end if;
    return ram_v;
  end function;

  signal ram       : ram_t := init_ram(G_INIT_FILE);
  signal rdata_reg : inst_t := (others => '0');
begin

  rsp_o.rdata <= rdata_reg;
  rsp_o.ready <= '1';
  rsp_o.err   <= '0';

  process (clk_i)
    variable v_idx : natural;
  begin
    if rising_edge(clk_i) then
      if req_i.en = '1' then
        -- 128-bit bundle = 16 bytes [G_ADDR_W+3:4]; 64-bit bundle = 8 bytes [G_ADDR_W+2:3]
        if G_BUNDLE_W = 64 then
          v_idx := to_integer(unsigned(req_i.addr(G_ADDR_W+2 downto 3)));
        else
          v_idx := to_integer(unsigned(req_i.addr(G_ADDR_W+3 downto 4)));
        end if;
        rdata_reg <= ram(v_idx);
      end if;
    end if;
  end process;

end architecture rtl;
