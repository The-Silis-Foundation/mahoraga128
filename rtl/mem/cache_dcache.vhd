-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0.8 - Parameterized Direct-Mapped Write-Back D-Cache
-- 100% Vendor-Independent VHDL-2008
-- When G_CACHE_EN = false: zero-cycle direct bypass (0 extra LUTs / FFs).
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity cache_dcache is
  generic (
    G_CACHE_EN  : boolean := false;
    G_DCACHE_KB : natural := 4
  );
  port (
    clk_i      : in  std_logic;
    rst_i      : in  std_logic;
    flush_i    : in  std_logic := '0';
    -- Core-side interface
    core_req_i : in  dmem_req_t;
    core_rsp_o : out dmem_rsp_t;
    -- Backing memory interface
    mem_req_o  : out dmem_req_t;
    mem_rsp_i  : in  dmem_rsp_t;
    -- Observability counters (optional)
    hit_o      : out std_logic;
    miss_o     : out std_logic
  );
end entity cache_dcache;

architecture rtl of cache_dcache is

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
    constant LINE_BYTES : natural := XLEN / 8;
    constant OFF_BITS   : natural := clog2(LINE_BYTES);
    constant RAW_LINES  : natural := (G_DCACHE_KB * 1024) / LINE_BYTES;
    constant IDX_BITS   : natural := clog2(RAW_LINES);
    constant NUM_LINES  : natural := 2 ** IDX_BITS;
    constant TAG_BITS   : natural := XLEN - IDX_BITS - OFF_BITS;

    type tag_arr_t  is array (0 to NUM_LINES - 1) of std_logic_vector(TAG_BITS - 1 downto 0);
    type data_arr_t is array (0 to NUM_LINES - 1) of xlen_t;
    type dc_state_t is (DC_IDLE, DC_WB_REQ, DC_REFILL_REQ, DC_REFILL_WAIT, DC_FLUSH_REQ);

    signal valid_reg  : std_logic_vector(0 to NUM_LINES - 1) := (others => '0');
    signal dirty_reg  : std_logic_vector(0 to NUM_LINES - 1) := (others => '0');
    signal tag_reg    : tag_arr_t  := (others => (others => '0'));
    signal data_reg   : data_arr_t := (others => (others => '0'));
    signal state_reg  : dc_state_t := DC_IDLE;

    signal pend_req   : dmem_req_t := DMEM_REQ_IDLE;
    signal pend_idx   : natural range 0 to NUM_LINES - 1 := 0;
    signal pend_tag   : std_logic_vector(TAG_BITS - 1 downto 0) := (others => '0');
    signal wb_addr    : xlen_t := (others => '0');
    signal wb_data    : xlen_t := (others => '0');
    signal flush_idx  : natural range 0 to NUM_LINES - 1 := 0;
    signal rsp_data   : xlen_t := (others => '0');
    signal hit_r      : std_logic := '0';
    signal miss_r     : std_logic := '0';

    signal cur_idx    : natural range 0 to NUM_LINES - 1;
    signal cur_tag    : std_logic_vector(TAG_BITS - 1 downto 0);
    signal cur_hit    : std_logic;

    function merge_wdata(
      old_w : xlen_t;
      new_w : xlen_t;
      strb  : wstrb_t
    ) return xlen_t is
      variable v : xlen_t := old_w;
    begin
      for b in 0 to (XLEN / 8) - 1 loop
        if strb(b) = '1' then
          v(b * 8 + 7 downto b * 8) := new_w(b * 8 + 7 downto b * 8);
        end if;
      end loop;
      return v;
    end function;

    function make_line_addr(
      tag : std_logic_vector(TAG_BITS - 1 downto 0);
      idx : natural
    ) return xlen_t is
      variable v : xlen_t := (others => '0');
    begin
      v(XLEN - 1 downto OFF_BITS + IDX_BITS) := tag;
      v(OFF_BITS + IDX_BITS - 1 downto OFF_BITS) := std_logic_vector(to_unsigned(idx, IDX_BITS));
      return v;
    end function;
  begin
    cur_idx <= to_integer(unsigned(core_req_i.addr(OFF_BITS + IDX_BITS - 1 downto OFF_BITS)));
    cur_tag <= core_req_i.addr(XLEN - 1 downto OFF_BITS + IDX_BITS);
    cur_hit <= '1' when (core_req_i.en = '1' and valid_reg(cur_idx) = '1' and tag_reg(cur_idx) = cur_tag) else '0';

    hit_o  <= hit_r;
    miss_o <= miss_r;

    p_comb : process (all)
    begin
      mem_req_o        <= DMEM_REQ_IDLE;
      core_rsp_o.rdata <= rsp_data;
      core_rsp_o.ready <= '1';
      core_rsp_o.err   <= '0';

      case state_reg is
        when DC_IDLE =>
          if flush_i = '1' then
            core_rsp_o.ready <= '0';
          elsif core_req_i.en = '1' and cur_hit = '0' then
            core_rsp_o.ready <= '0';
          end if;

        when DC_WB_REQ =>
          mem_req_o.en     <= '1';
          mem_req_o.we     <= '1';
          mem_req_o.wstrb  <= (others => '1');
          mem_req_o.addr   <= wb_addr;
          mem_req_o.wdata  <= wb_data;
          core_rsp_o.ready <= '0';

        when DC_REFILL_REQ =>
          mem_req_o.en     <= '1';
          mem_req_o.we     <= '0';
          mem_req_o.addr   <= make_line_addr(pend_tag, pend_idx);
          core_rsp_o.ready <= '0';

        when DC_REFILL_WAIT =>
          core_rsp_o.ready <= '0';

        when DC_FLUSH_REQ =>
          core_rsp_o.ready <= '0';
          if valid_reg(flush_idx) = '1' and dirty_reg(flush_idx) = '1' then
            mem_req_o.en    <= '1';
            mem_req_o.we    <= '1';
            mem_req_o.wstrb <= (others => '1');
            mem_req_o.addr  <= make_line_addr(tag_reg(flush_idx), flush_idx);
            mem_req_o.wdata <= data_reg(flush_idx);
          end if;
      end case;
    end process p_comb;

    p_seq : process (clk_i)
      variable v_line : xlen_t;
    begin
      if rising_edge(clk_i) then
        hit_r  <= '0';
        miss_r <= '0';
        if rst_i = '1' then
          valid_reg <= (others => '0');
          dirty_reg <= (others => '0');
          state_reg <= DC_IDLE;
          rsp_data  <= (others => '0');
          flush_idx <= 0;
        else
          case state_reg is
            when DC_IDLE =>
              if flush_i = '1' then
                flush_idx <= 0;
                state_reg <= DC_FLUSH_REQ;
              elsif core_req_i.en = '1' then
                if cur_hit = '1' then
                  hit_r <= '1';
                  if core_req_i.we = '1' then
                    data_reg(cur_idx)  <= merge_wdata(data_reg(cur_idx), core_req_i.wdata, core_req_i.wstrb);
                    dirty_reg(cur_idx) <= '1';
                  else
                    rsp_data <= data_reg(cur_idx);
                  end if;
                else
                  miss_r    <= '1';
                  pend_req  <= core_req_i;
                  pend_idx  <= cur_idx;
                  pend_tag  <= cur_tag;
                  if valid_reg(cur_idx) = '1' and dirty_reg(cur_idx) = '1' then
                    wb_addr   <= make_line_addr(tag_reg(cur_idx), cur_idx);
                    wb_data   <= data_reg(cur_idx);
                    state_reg <= DC_WB_REQ;
                  else
                    state_reg <= DC_REFILL_REQ;
                  end if;
                end if;
              end if;

            when DC_WB_REQ =>
              if mem_rsp_i.ready = '1' then
                dirty_reg(pend_idx) <= '0';
                state_reg           <= DC_REFILL_REQ;
              end if;

            when DC_REFILL_REQ =>
              if mem_rsp_i.ready = '1' then
                state_reg <= DC_REFILL_WAIT;
              end if;

            when DC_REFILL_WAIT =>
              if mem_rsp_i.ready = '1' then
                v_line := mem_rsp_i.rdata;
                if pend_req.we = '1' then
                  v_line              := merge_wdata(v_line, pend_req.wdata, pend_req.wstrb);
                  dirty_reg(pend_idx) <= '1';
                else
                  dirty_reg(pend_idx) <= '0';
                end if;
                valid_reg(pend_idx) <= '1';
                tag_reg(pend_idx)   <= pend_tag;
                data_reg(pend_idx)  <= v_line;
                rsp_data            <= v_line;
                state_reg           <= DC_IDLE;
              end if;

            when DC_FLUSH_REQ =>
              if valid_reg(flush_idx) = '1' and dirty_reg(flush_idx) = '1' then
                if mem_rsp_i.ready = '1' then
                  dirty_reg(flush_idx) <= '0';
                  if flush_idx = NUM_LINES - 1 then
                    state_reg <= DC_IDLE;
                  else
                    flush_idx <= flush_idx + 1;
                  end if;
                end if;
              else
                if flush_idx = NUM_LINES - 1 then
                  state_reg <= DC_IDLE;
                else
                  flush_idx <= flush_idx + 1;
                end if;
              end if;
          end case;
        end if;
      end if;
    end process p_seq;
  end generate gen_cache;

end architecture rtl;
