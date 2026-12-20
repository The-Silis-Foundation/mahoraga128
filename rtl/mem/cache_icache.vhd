-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.8 - Parameterized Direct-Mapped I-Cache with FENCE.I
-- 100% Vendor-Independent VHDL-2008
-- When G_CACHE_EN = false: zero-cycle direct bypass (0 extra LUTs / FFs).
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity cache_icache is
  generic (
    G_CACHE_EN  : boolean := false;
    G_ICACHE_KB : natural := 4;
    G_BUNDLE_W  : natural := 128
  );
  port (
    clk_i      : in  std_logic;
    rst_i      : in  std_logic;
    fence_i_i  : in  std_logic := '0';
    -- Core-side interface
    core_req_i : in  imem_req_t;
    core_rsp_o : out imem_rsp_t;
    -- Backing memory interface
    mem_req_o  : out imem_req_t;
    mem_rsp_i  : in  imem_rsp_t;
    -- Observability counters (optional)
    hit_o      : out std_logic;
    miss_o     : out std_logic
  );
end entity cache_icache;

architecture rtl of cache_icache is

  function clog2(n : natural) return natural is
    variable v : natural := 0;
    variable r : natural := 1;
  begin
    while r < n loop
      r := r * 2;
      v := v + 1;
    end loop;
    return v;
  end function;

begin

  gen_bypass : if not G_CACHE_EN generate
    mem_req_o  <= core_req_i;
    core_rsp_o <= mem_rsp_i;
    hit_o      <= '0';
    miss_o     <= '0';
  end generate gen_bypass;

  gen_cache : if G_CACHE_EN generate
    constant LINE_BYTES : natural := G_BUNDLE_W / 8;
    constant OFF_BITS   : natural := clog2(LINE_BYTES);
    constant RAW_LINES  : natural := (G_ICACHE_KB * 1024) / LINE_BYTES;
    constant IDX_BITS   : natural := clog2(RAW_LINES);
    constant NUM_LINES  : natural := 2 ** IDX_BITS;
    constant TAG_BITS   : natural := XLEN - IDX_BITS - OFF_BITS;

    type tag_arr_t  is array (0 to NUM_LINES - 1) of std_logic_vector(TAG_BITS - 1 downto 0);
    type data_arr_t is array (0 to NUM_LINES - 1) of inst_t;
    type ic_state_t is (IC_IDLE, IC_REFILL_REQ, IC_REFILL_WAIT);

    signal valid_reg : std_logic_vector(0 to NUM_LINES - 1) := (others => '0');
    signal tag_reg   : tag_arr_t  := (others => (others => '0'));
    signal data_reg  : data_arr_t := (others => (others => '0'));
    signal state_reg : ic_state_t := IC_IDLE;
    signal miss_addr : xlen_t := (others => '0');
    signal miss_idx  : natural range 0 to NUM_LINES - 1 := 0;
    signal miss_tag  : std_logic_vector(TAG_BITS - 1 downto 0) := (others => '0');
    signal req_rdata : inst_t := (others => '0');
    signal hit_r     : std_logic := '0';
    signal miss_r    : std_logic := '0';
    signal last_hit  : std_logic := '0';
    signal last_data : inst_t := (others => '0');

    signal cur_idx   : natural range 0 to NUM_LINES - 1;
    signal cur_tag   : std_logic_vector(TAG_BITS - 1 downto 0);
    signal cur_hit   : std_logic;
  begin
    cur_idx <= to_integer(unsigned(core_req_i.addr(OFF_BITS + IDX_BITS - 1 downto OFF_BITS)));
    cur_tag <= core_req_i.addr(XLEN - 1 downto OFF_BITS + IDX_BITS);
    -- Tag compare depends strictly on addr (not core_req_i.en) to avoid a
    -- combinational loop with mahoraga_core's stall_ext -> virt_imem_req.en.
    cur_hit <= '1' when (valid_reg(cur_idx) = '1' and tag_reg(cur_idx) = cur_tag) else '0';

    hit_o  <= hit_r;
    miss_o <= miss_r;

    p_comb : process (all)
    begin
      mem_req_o        <= IMEM_REQ_IDLE;
      core_rsp_o.rdata <= last_data;
      core_rsp_o.ready <= '1';
      core_rsp_o.err   <= '0';

      case state_reg is
        when IC_IDLE =>
          if cur_hit = '0' then
            core_rsp_o.ready <= '0';
          end if;

        when IC_REFILL_REQ =>
          mem_req_o.en     <= '1';
          mem_req_o.addr   <= miss_addr;
          core_rsp_o.ready <= '0';

        when IC_REFILL_WAIT =>
          core_rsp_o.ready <= mem_rsp_i.ready;
          core_rsp_o.rdata <= mem_rsp_i.rdata;
          core_rsp_o.err   <= mem_rsp_i.err;
      end case;
    end process p_comb;

    p_seq : process (clk_i)
    begin
      if rising_edge(clk_i) then
        hit_r  <= '0';
        miss_r <= '0';
        if rst_i = '1' or fence_i_i = '1' then
          valid_reg <= (others => '0');
          state_reg <= IC_IDLE;
          last_hit  <= '0';
          if rst_i = '1' then
            last_data <= (others => '0');
            req_rdata <= (others => '0');
          end if;
        else
          case state_reg is
            when IC_IDLE =>
              if cur_hit = '1' then
                last_hit  <= '1';
                last_data <= data_reg(cur_idx);
                hit_r     <= '1';
              else
                last_hit  <= '0';
                miss_addr <= core_req_i.addr;
                miss_idx  <= cur_idx;
                miss_tag  <= cur_tag;
                miss_r    <= '1';
                state_reg <= IC_REFILL_REQ;
              end if;

            when IC_REFILL_REQ =>
              if mem_rsp_i.ready = '1' then
                state_reg <= IC_REFILL_WAIT;
              end if;

            when IC_REFILL_WAIT =>
              if mem_rsp_i.ready = '1' then
                valid_reg(miss_idx) <= '1';
                tag_reg(miss_idx)   <= miss_tag;
                data_reg(miss_idx)  <= mem_rsp_i.rdata;
                last_data           <= mem_rsp_i.rdata;
                last_hit            <= '1';
                state_reg           <= IC_IDLE;
              end if;
          end case;
        end if;
      end if;
    end process p_seq;
  end generate gen_cache;

end architecture rtl;
