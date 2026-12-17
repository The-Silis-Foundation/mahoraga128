-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Default Unified True Dual-Port (TDP) Data RAM
-- Byte-addressable, read-first on R+W, LSU0 priority on W+W + wcoll_o pulse
-- 100% Vendor-Independent VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.mahoraga_pkg.all;

entity mem_dmem_tdp is
  generic (
    G_ADDR_W    : natural := 12; -- 2^12 words (16 KiB @ XLEN=32)
    G_INIT_FILE : string  := ""
  );
  port (
    clk_i   : in  std_logic;
    req_i   : in  dmem_req_arr_t;
    rsp_o   : out dmem_rsp_arr_t;
    wcoll_o : out std_logic
  );
end entity mem_dmem_tdp;

architecture rtl of mem_dmem_tdp is
  constant DEPTH     : natural := 2 ** G_ADDR_W;
  constant WORD_SHFT : natural := 2 + (XLEN/64); -- 2 for XLEN=32, 3 for XLEN=64
  type ram_t is array (0 to DEPTH-1) of xlen_t;

  impure function init_ram(fname : string) return ram_t is
    file f          : text;
    variable l      : line;
    variable ok     : boolean;
    variable ram_v  : ram_t := (others => (others => '0'));
    variable idx    : natural := 0;
    variable word_v : xlen_t;
  begin
    if fname /= "" then
      file_open(f, fname, read_mode);
      while not endfile(f) and idx < DEPTH loop
        readline(f, l);
        if l'length > 0 then
          hread(l, word_v, ok);
          if ok then
            ram_v(idx) := word_v;
            idx := idx + 1;
          end if;
        end if;
      end loop;
      file_close(f);
    end if;
    return ram_v;
  end function;

  signal ram       : ram_t := init_ram(G_INIT_FILE);
  signal rdata_reg : xlen_arr_t(0 to N_LSU-1) := (others => (others => '0'));
  signal wcoll_reg : std_logic := '0';
begin

  wcoll_o <= wcoll_reg;

  gen_rsp : for p in 0 to N_LSU-1 generate
    rsp_o(p).rdata <= rdata_reg(p);
    rsp_o(p).ready <= '1';
    rsp_o(p).err   <= '0';
  end generate gen_rsp;

  process (clk_i)
    variable v_idx0  : natural;
    variable v_idx1  : natural;
    variable v_word  : xlen_t;
    variable v_same  : boolean;
    variable v_we0   : boolean;
    variable v_we1   : boolean;
  begin
    if rising_edge(clk_i) then
      wcoll_reg <= '0';

      v_idx0 := to_integer(unsigned(req_i(0).addr(G_ADDR_W+WORD_SHFT-1 downto WORD_SHFT)));
      v_we0  := (req_i(0).en = '1') and (req_i(0).we = '1');

      if N_LSU > 1 then
        v_idx1 := to_integer(unsigned(req_i(1).addr(G_ADDR_W+WORD_SHFT-1 downto WORD_SHFT)));
        v_we1  := (req_i(1).en = '1') and (req_i(1).we = '1');
        v_same := (v_idx0 = v_idx1);
      else
        v_idx1 := 0;
        v_we1  := false;
        v_same := false;
      end if;

      -- Deterministic read-first: capture old memory contents before writes
      if req_i(0).en = '1' then
        rdata_reg(0) <= ram(v_idx0);
      end if;
      if N_LSU > 1 and req_i(1).en = '1' then
        rdata_reg(1) <= ram(v_idx1);
      end if;

      -- Port 1 write (suppressed if colliding with Port 0 write)
      if N_LSU > 1 and v_we1 then
        if v_we0 and v_same then
          -- LSU0 wins deterministically; assert 1-cycle wcoll_o pulse
          wcoll_reg <= '1';
        else
          v_word := ram(v_idx1);
          for b in 0 to (XLEN/8)-1 loop
            if req_i(1).wstrb(b) = '1' then
              v_word((b+1)*8-1 downto b*8) := req_i(1).wdata((b+1)*8-1 downto b*8);
            end if;
          end loop;
          ram(v_idx1) <= v_word;
        end if;
      end if;

      -- Port 0 write (always wins)
      if v_we0 then
        v_word := ram(v_idx0);
        for b in 0 to (XLEN/8)-1 loop
          if req_i(0).wstrb(b) = '1' then
            v_word((b+1)*8-1 downto b*8) := req_i(0).wdata((b+1)*8-1 downto b*8);
          end if;
        end loop;
        ram(v_idx0) <= v_word;
      end if;
    end if;
  end process;

end architecture rtl;
