-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Registered Load/Store Unit (LSU) with Base+Offset AGU
-- 100% Vendor-Independent VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity fu_lsu is
  generic (
    G_ATOMIC_EN : boolean := false
  );
  port (
    clk_i        : in  std_logic;
    rst_i        : in  std_logic;
    stall_i      : in  std_logic := '0';
    -- Optional reservation invalidation (traps, MRET/SRET, cross-LSU store)
    resv_clear_i : in  std_logic := '0';
    -- Transport bus operand/trigger ports
    addr_we_i  : in  std_logic;
    addr_i     : in  xlen_t;
    wdata_we_i : in  std_logic;
    wdata_i    : in  xlen_t;
    trig_we_i  : in  std_logic;
    trig_op_i  : in  std_logic_vector(3 downto 0);
    trig_off_i : in  xlen_t;
    -- Bus output
    rdata_o    : out xlen_t;
    -- External memory request/response
    dmem_req_o : out dmem_req_t;
    dmem_rsp_i : in  dmem_rsp_t;
    stall_o    : out std_logic;
    err_o      : out std_logic
  );
end entity fu_lsu;

architecture rtl of fu_lsu is
  constant BYTE_OFF_W : natural := 2 + (XLEN/64); -- 2 for XLEN=32, 3 for XLEN=64

  signal base_reg     : xlen_t := (others => '0');
  signal wdata_reg    : xlen_t := (others => '0');
  signal eff_addr_reg : xlen_t := (others => '0');
  signal opc_reg      : std_logic_vector(3 downto 0) := (others => '0');
  signal req_pend_reg : std_logic := '0';
  signal rsp_pend_reg : std_logic := '0';
  signal rsp_opc_reg   : std_logic_vector(3 downto 0) := (others => '0');
  signal rsp_boff_reg  : std_logic_vector(BYTE_OFF_W-1 downto 0) := (others => '0');
  signal rdata_reg     : xlen_t := (others => '0');
  -- Optional 1-entry LR/SC reservation (used only when G_ATOMIC_EN = true)
  signal resv_valid_r  : std_logic := '0';
  signal resv_addr_r   : xlen_t := (others => '0');

  signal is_store      : boolean;
begin

  is_store <= (opc_reg = LSU_OP_ST_B) or (opc_reg = LSU_OP_ST_H) or
              (opc_reg = LSU_OP_ST_W) or (opc_reg = LSU_OP_ST_D) or
              (G_ATOMIC_EN and (opc_reg = LSU_OP_SC_W or opc_reg = LSU_OP_SC_D));

  rdata_o <= rdata_reg;
  stall_o <= '1' when ((req_pend_reg = '1' or rsp_pend_reg = '1') and dmem_rsp_i.ready = '0') else '0';
  err_o   <= rsp_pend_reg and dmem_rsp_i.err;

  -- Combinational memory request driven strictly from registered AGU/operand state
  process (req_pend_reg, eff_addr_reg, opc_reg, wdata_reg, is_store)
    variable v_req  : dmem_req_t;
    variable v_boff : natural;
  begin
    v_req := DMEM_REQ_IDLE;
    if req_pend_reg = '1' then
      v_req.en   := '1';
      v_req.addr := eff_addr_reg;
      v_boff     := to_integer(unsigned(eff_addr_reg(BYTE_OFF_W-1 downto 0)));
      if is_store then
        v_req.we := '1';
        case opc_reg is
          when LSU_OP_ST_B =>
            v_req.wstrb := std_logic_vector(shift_left(to_unsigned(1, XLEN/8), v_boff));
            v_req.wdata := std_logic_vector(shift_left(resize(unsigned(wdata_reg(7 downto 0)), XLEN), v_boff * 8));
          when LSU_OP_ST_H =>
            v_req.wstrb := std_logic_vector(shift_left(to_unsigned(3, XLEN/8), v_boff));
            v_req.wdata := std_logic_vector(shift_left(resize(unsigned(wdata_reg(15 downto 0)), XLEN), v_boff * 8));
          when LSU_OP_ST_W | LSU_OP_SC_W =>
            if XLEN = 64 and v_boff >= 4 then
              v_req.wstrb := std_logic_vector(shift_left(to_unsigned(15, XLEN/8), 4));
              v_req.wdata := std_logic_vector(shift_left(resize(unsigned(wdata_reg(31 downto 0)), XLEN), 32));
            else
              v_req.wstrb := std_logic_vector(to_unsigned(15, XLEN/8));
              v_req.wdata := std_logic_vector(resize(unsigned(wdata_reg(31 downto 0)), XLEN));
            end if;
          when others => -- ST_D | SC_D
            v_req.wstrb := (others => '1');
            v_req.wdata := wdata_reg;
        end case;
      end if;
    end if;
    dmem_req_o <= v_req;
  end process;

  process (clk_i)
    variable v_base  : xlen_t;
    variable v_eff   : xlen_t;
    variable v_boff  : natural;
    variable v_byte  : std_logic_vector(7 downto 0);
    variable v_half  : std_logic_vector(15 downto 0);
    variable v_word  : std_logic_vector(31 downto 0);
    variable v_rdata : xlen_t;
    variable v_sc_ok : boolean;
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        base_reg     <= (others => '0');
        wdata_reg    <= (others => '0');
        eff_addr_reg <= (others => '0');
        opc_reg      <= (others => '0');
        req_pend_reg <= '0';
        rsp_pend_reg <= '0';
        rsp_opc_reg  <= (others => '0');
        rsp_boff_reg <= (others => '0');
        rdata_reg    <= (others => '0');
        resv_valid_r <= '0';
        resv_addr_r  <= (others => '0');
      elsif stall_i = '0' then
        if G_ATOMIC_EN and resv_clear_i = '1' then
          resv_valid_r <= '0';
        end if;
        -- Latch new bus inputs
        if addr_we_i = '1' then
          base_reg <= addr_i;
          v_base   := addr_i;
        else
          v_base   := base_reg;
        end if;
        if wdata_we_i = '1' then
          wdata_reg <= wdata_i;
        end if;
        if trig_we_i = '1' then
          -- Pre-compute effective address on the trigger edge (removes 32-bit
          -- CARRY4 adder from the critical path into mmu_sv32 / dmem_req_o.addr).
          v_eff := std_logic_vector(unsigned(v_base) + unsigned(trig_off_i));
          eff_addr_reg <= v_eff;
          opc_reg      <= trig_op_i;
          if G_ATOMIC_EN and (trig_op_i = LSU_OP_SC_W or trig_op_i = LSU_OP_SC_D) then
            v_sc_ok := (resv_valid_r = '1') and (resv_addr_r = v_eff) and (resv_clear_i = '0');
            resv_valid_r <= '0';
            if v_sc_ok then
              req_pend_reg <= '1';
              rdata_reg    <= (others => '0'); -- SC success = 0
            else
              req_pend_reg <= '0';
              rdata_reg    <= std_logic_vector(to_unsigned(1, XLEN)); -- SC fail = 1
            end if;
          elsif G_ATOMIC_EN and (trig_op_i = LSU_OP_LR_W or trig_op_i = LSU_OP_LR_D) then
            resv_valid_r <= '1';
            resv_addr_r  <= v_eff;
            req_pend_reg <= '1';
          else
            if G_ATOMIC_EN and (trig_op_i = LSU_OP_ST_B or trig_op_i = LSU_OP_ST_H or
                                trig_op_i = LSU_OP_ST_W or trig_op_i = LSU_OP_ST_D) then
              resv_valid_r <= '0';
            end if;
            req_pend_reg <= '1';
          end if;
        elsif req_pend_reg = '1' and dmem_rsp_i.ready = '1' then
          req_pend_reg <= '0';
        end if;

        -- Track load response stage
        if req_pend_reg = '1' and dmem_rsp_i.ready = '1' and (not is_store) then
          rsp_pend_reg <= '1';
          rsp_opc_reg  <= opc_reg;
          rsp_boff_reg <= eff_addr_reg(BYTE_OFF_W-1 downto 0);
        elsif rsp_pend_reg = '1' and dmem_rsp_i.ready = '1' then
          rsp_pend_reg <= '0';
        end if;

        -- Align & sign/zero-extend load response into registered output
        if rsp_pend_reg = '1' and dmem_rsp_i.ready = '1' then
          v_boff  := to_integer(unsigned(rsp_boff_reg));
          v_rdata := (others => '0');
          case rsp_opc_reg is
            when LSU_OP_LD_B =>
              v_byte  := std_logic_vector(resize(shift_right(unsigned(dmem_rsp_i.rdata), v_boff * 8), 8));
              v_rdata := std_logic_vector(resize(signed(v_byte), XLEN));
            when LSU_OP_LD_BU =>
              v_byte  := std_logic_vector(resize(shift_right(unsigned(dmem_rsp_i.rdata), v_boff * 8), 8));
              v_rdata := std_logic_vector(resize(unsigned(v_byte), XLEN));
            when LSU_OP_LD_H =>
              v_half  := std_logic_vector(resize(shift_right(unsigned(dmem_rsp_i.rdata), v_boff * 8), 16));
              v_rdata := std_logic_vector(resize(signed(v_half), XLEN));
            when LSU_OP_LD_HU =>
              v_half  := std_logic_vector(resize(shift_right(unsigned(dmem_rsp_i.rdata), v_boff * 8), 16));
              v_rdata := std_logic_vector(resize(unsigned(v_half), XLEN));
            when LSU_OP_LD_W | LSU_OP_LR_W =>
              if XLEN = 64 and v_boff >= 4 then
                v_word := std_logic_vector(resize(shift_right(unsigned(dmem_rsp_i.rdata), 32), 32));
              else
                v_word := dmem_rsp_i.rdata(31 downto 0);
              end if;
              v_rdata := std_logic_vector(resize(signed(v_word), XLEN));
            when others => -- LD_D | LR_D
              v_rdata := dmem_rsp_i.rdata;
          end case;
          rdata_reg <= v_rdata;
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
