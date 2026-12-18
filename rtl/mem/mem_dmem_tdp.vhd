-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Default Unified True Dual-Port (TDP) Data RAM
-- Byte-addressable, read-first on R+W, LSU0 priority on W+W + wcoll_o pulse
-- Textbook two-process TDP BRAM template (100% Vendor-Independent VHDL-2008)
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
  constant N_BYTES   : natural := XLEN / 8;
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

  shared variable ram : ram_t := init_ram(G_INIT_FILE);

  signal addr_a    : std_logic_vector(G_ADDR_W-1 downto 0);
  signal addr_b    : std_logic_vector(G_ADDR_W-1 downto 0);
  signal we_a      : std_logic_vector(N_BYTES-1 downto 0);
  signal we_b_raw  : std_logic_vector(N_BYTES-1 downto 0);
  signal we_b_eff  : std_logic_vector(N_BYTES-1 downto 0);
  signal same_wr   : std_logic;
  signal rdata_a   : xlen_t := (others => '0');
  signal rdata_b   : xlen_t := (others => '0');
  signal wcoll_reg : std_logic := '0';
begin

  wcoll_o <= wcoll_reg;

  addr_a <= req_i(0).addr(G_ADDR_W+WORD_SHFT-1 downto WORD_SHFT);
  we_a   <= req_i(0).wstrb when (req_i(0).en = '1' and req_i(0).we = '1') else (others => '0');

  rsp_o(0).rdata <= rdata_a;
  rsp_o(0).ready <= '1';
  rsp_o(0).err   <= '0';

  gen_port_b_sig : if N_LSU > 1 generate
    addr_b   <= req_i(1).addr(G_ADDR_W+WORD_SHFT-1 downto WORD_SHFT);
    we_b_raw <= req_i(1).wstrb when (req_i(1).en = '1' and req_i(1).we = '1') else (others => '0');
    same_wr  <= '1' when (req_i(0).en = '1' and req_i(0).we = '1' and
                          req_i(1).en = '1' and req_i(1).we = '1' and
                          addr_a = addr_b) else '0';
    we_b_eff <= (others => '0') when same_wr = '1' else we_b_raw;

    rsp_o(1).rdata <= rdata_b;
    rsp_o(1).ready <= '1';
    rsp_o(1).err   <= '0';
  end generate gen_port_b_sig;

  gen_no_port_b_sig : if N_LSU = 1 generate
    addr_b   <= (others => '0');
    we_b_raw <= (others => '0');
    same_wr  <= '0';
    we_b_eff <= (others => '0');
  end generate gen_no_port_b_sig;

  -- Collision flag register (outside RAM processes for clean TDP BRAM inference)
  process (clk_i)
  begin
    if rising_edge(clk_i) then
      wcoll_reg <= same_wr;
    end if;
  end process;

  -- Port A (LSU0): read-first synchronous TDP port with byte-write enables
  process (clk_i)
    variable idx_a : natural range 0 to DEPTH-1;
  begin
    if rising_edge(clk_i) then
      if req_i(0).en = '1' then
        idx_a   := to_integer(unsigned(addr_a));
        rdata_a <= ram(idx_a);
        for b in 0 to N_BYTES-1 loop
          if we_a(b) = '1' then
            ram(idx_a)((b+1)*8-1 downto b*8) := req_i(0).wdata((b+1)*8-1 downto b*8);
          end if;
        end loop;
      end if;
    end if;
  end process;

  -- Port B (LSU1): read-first synchronous TDP port with collision-masked byte-write enables
  gen_port_b : if N_LSU > 1 generate
    process (clk_i)
      variable idx_b : natural range 0 to DEPTH-1;
    begin
      if rising_edge(clk_i) then
        if req_i(1).en = '1' then
          idx_b   := to_integer(unsigned(addr_b));
          rdata_b <= ram(idx_b);
          for b in 0 to N_BYTES-1 loop
            if we_b_eff(b) = '1' then
              ram(idx_b)((b+1)*8-1 downto b*8) := req_i(1).wdata((b+1)*8-1 downto b*8);
            end if;
          end loop;
        end if;
      end if;
    end process;
  end generate gen_port_b;

end architecture rtl;
