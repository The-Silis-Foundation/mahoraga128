-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Registered ALU + Global LANE SWAR Functional Unit
-- 100% Vendor-Independent VHDL-2008
-- Zero combinational path from bus to bus (registered inputs & outputs)
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity fu_alu_swar is
  generic (
    G_SWAR_NIBBLE_EN : boolean := SWAR_NIBBLE_EN;
    G_ALU_LATENCY    : integer range 1 to 2 := 2
  );
  port (
    clk_i      : in  std_logic;
    rst_i      : in  std_logic;
    stall_i    : in  std_logic := '0';
    -- Input operand/trigger ports (from transport buses)
    a_we_i     : in  std_logic;
    a_data_i   : in  xlen_t;
    m_we_i     : in  std_logic;
    m_data_i   : in  xlen_t;
    trig_we_i  : in  std_logic;
    trig_op_i  : in  std_logic_vector(3 downto 0);
    trig_b_i   : in  xlen_t;
    lane_i     : in  lane_mode_t;
    -- Registered outputs (to transport buses & GCU flags)
    res_o      : out xlen_t;
    flags_we_o : out std_logic;
    flag_z_o   : out std_logic;
    flag_c_o   : out std_logic;
    flag_any_o : out std_logic;
    flag_all_o : out std_logic
  );
end entity fu_alu_swar;

architecture rtl of fu_alu_swar is
  signal op_a_reg   : xlen_t := (others => '0');
  signal op_b_reg   : xlen_t := (others => '0');
  signal op_m_reg   : xlen_t := (others => '0');
  signal opc_reg    : std_logic_vector(3 downto 0) := (others => '0');
  signal lane_reg   : lane_mode_t := LANE_1X;
  signal trig_reg   : std_logic := '0';

  signal res_reg    : xlen_t := (others => '0');
  signal f_we_reg   : std_logic := '0';
  signal f_z_reg    : std_logic := '0';
  signal f_c_reg    : std_logic := '0';
  signal f_any_reg  : std_logic := '0';
  signal f_all_reg  : std_logic := '0';

  -- Compute one SWAR lane of width W (8, 16, 32, 64, or 4)
  procedure eval_lane(
    constant W      : in  natural;
    constant a_vec  : in  std_logic_vector;
    constant b_vec  : in  std_logic_vector;
    constant m_vec  : in  std_logic_vector;
    constant opc    : in  std_logic_vector(3 downto 0);
    variable r_vec  : out std_logic_vector;
    variable carry  : out std_logic;
    variable nz     : out std_logic
  ) is
    variable ua, ub  : unsigned(W downto 0);
    variable sa, sb  : signed(W downto 0);
    variable sum_u   : unsigned(W downto 0);
    variable diff_u  : unsigned(W downto 0);
    variable sum_s   : signed(W downto 0);
    variable diff_s  : signed(W downto 0);
    variable res_v   : std_logic_vector(W-1 downto 0);
    constant MAX_S   : signed(W-1 downto 0) := ('0', others => '1');
    constant MIN_S   : signed(W-1 downto 0) := ('1', others => '0');
  begin
    ua := unsigned('0' & a_vec);
    ub := unsigned('0' & b_vec);
    sa := resize(signed(a_vec), W+1);
    sb := resize(signed(b_vec), W+1);
    carry := '0';
    res_v := (others => '0');

    case opc is
      when ALU_OP_ADD =>
        sum_u := ua + ub;
        res_v := std_logic_vector(sum_u(W-1 downto 0));
        carry := sum_u(W);

      when ALU_OP_SUB =>
        diff_u := ua - ub;
        res_v  := std_logic_vector(diff_u(W-1 downto 0));
        carry  := not diff_u(W); -- borrow-free = carry

      when ALU_OP_ADD_SAT =>
        sum_s := sa + sb;
        if sum_s(W) = '0' and sum_s(W-1) = '1' then
          res_v := std_logic_vector(MAX_S);
          carry := '1';
        elsif sum_s(W) = '1' and sum_s(W-1) = '0' then
          res_v := std_logic_vector(MIN_S);
          carry := '1';
        else
          res_v := std_logic_vector(sum_s(W-1 downto 0));
        end if;

      when ALU_OP_SUB_SAT =>
        diff_s := sa - sb;
        if diff_s(W) = '0' and diff_s(W-1) = '1' then
          res_v := std_logic_vector(MAX_S);
          carry := '1';
        elsif diff_s(W) = '1' and diff_s(W-1) = '0' then
          res_v := std_logic_vector(MIN_S);
          carry := '1';
        else
          res_v := std_logic_vector(diff_s(W-1 downto 0));
        end if;

      when ALU_OP_MIN =>
        if signed(a_vec) < signed(b_vec) then
          res_v := a_vec;
        else
          res_v := b_vec;
        end if;

      when ALU_OP_MAX =>
        if signed(a_vec) > signed(b_vec) then
          res_v := a_vec;
        else
          res_v := b_vec;
        end if;

      when ALU_OP_AND =>
        res_v := a_vec and b_vec;

      when ALU_OP_OR =>
        res_v := a_vec or b_vec;

      when ALU_OP_XOR =>
        res_v := a_vec xor b_vec;

      when ALU_OP_NOT =>
        res_v := not b_vec;

      when ALU_OP_CMP_EQ =>
        if a_vec = b_vec then
          res_v := (others => '1');
        else
          res_v := (others => '0');
        end if;

      when ALU_OP_CMP_LTU =>
        if unsigned(a_vec) < unsigned(b_vec) then
          res_v := (others => '1');
        else
          res_v := (others => '0');
        end if;

      when ALU_OP_CMP_LTS =>
        if signed(a_vec) < signed(b_vec) then
          res_v := (others => '1');
        else
          res_v := (others => '0');
        end if;

      when ALU_OP_SELECT_MASK =>
        res_v := (a_vec and m_vec) or (b_vec and (not m_vec));

      when ALU_OP_CMP_GTU =>
        if unsigned(b_vec) < unsigned(a_vec) then
          res_v := (others => '1');
        else
          res_v := (others => '0');
        end if;

      when ALU_OP_CMP_GTS =>
        if signed(b_vec) < signed(a_vec) then
          res_v := (others => '1');
        else
          res_v := (others => '0');
        end if;

      when others =>
        res_v := (others => '0');
    end case;

    r_vec := res_v;
    if unsigned(res_v) /= 0 then
      nz := '1';
    else
      nz := '0';
    end if;
  end procedure;

begin

  res_o      <= res_reg;
  flags_we_o <= f_we_reg;
  flag_z_o   <= f_z_reg;
  flag_c_o   <= f_c_reg;
  flag_any_o <= f_any_reg;
  flag_all_o <= f_all_reg;

  process (clk_i)
    variable v_res   : xlen_t;
    variable v_c     : std_logic;
    variable v_any   : std_logic;
    variable v_all   : std_logic;
    variable v_nz    : std_logic;
    variable v_lres1 : std_logic_vector(XLEN-1 downto 0);
    variable v_lres2 : std_logic_vector(XLEN/2-1 downto 0);
    variable v_lres4 : std_logic_vector(XLEN/4-1 downto 0);
    variable v_lres8 : std_logic_vector(XLEN/8-1 downto 0);
    variable v_eff_a : xlen_t;
    variable v_eff_m : xlen_t;
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        op_a_reg  <= (others => '0');
        op_b_reg  <= (others => '0');
        op_m_reg  <= (others => '0');
        opc_reg   <= (others => '0');
        lane_reg  <= LANE_1X;
        trig_reg  <= '0';
        res_reg   <= (others => '0');
        f_we_reg  <= '0';
        f_z_reg   <= '0';
        f_c_reg   <= '0';
        f_any_reg <= '0';
        f_all_reg <= '0';
      elsif stall_i = '0' then
        -- Stage 1: Register input operand/trigger ports
        if a_we_i = '1' then
          op_a_reg <= a_data_i;
        end if;
        if m_we_i = '1' then
          op_m_reg <= m_data_i;
        end if;
        if G_ALU_LATENCY = 2 then
          trig_reg <= trig_we_i;
          if trig_we_i = '1' then
            op_b_reg <= trig_b_i;
            opc_reg  <= trig_op_i;
            lane_reg <= lane_i;
          end if;
        end if;

        -- Compute stage:
        --   G_ALU_LATENCY = 2: Stage 2 computes from registered Stage 1 inputs (default v0.5.1)
        --   G_ALU_LATENCY = 1: Single-cycle trigger -> registered output/flags (v0.6 option)
        if (G_ALU_LATENCY = 2 and trig_reg = '1') or (G_ALU_LATENCY = 1 and trig_we_i = '1') then
          f_we_reg <= '1';
          v_res := (others => '0');
          v_c   := '0';
          v_any := '0';
          v_all := '1';

          if G_ALU_LATENCY = 1 then
            if a_we_i = '1' then
              v_eff_a := a_data_i;
            else
              v_eff_a := op_a_reg;
            end if;
            if m_we_i = '1' then
              v_eff_m := m_data_i;
            else
              v_eff_m := op_m_reg;
            end if;
            case lane_i is
              when LANE_1X =>
                eval_lane(XLEN, v_eff_a, trig_b_i, v_eff_m, trig_op_i, v_lres1, v_c, v_nz);
                v_res := v_lres1;
                v_any := v_nz;
                v_all := v_nz;

              when LANE_2X =>
                for i in 0 to 1 loop
                  eval_lane(
                    XLEN/2,
                    v_eff_a((i+1)*(XLEN/2)-1 downto i*(XLEN/2)),
                    trig_b_i((i+1)*(XLEN/2)-1 downto i*(XLEN/2)),
                    v_eff_m((i+1)*(XLEN/2)-1 downto i*(XLEN/2)),
                    trig_op_i, v_lres2, v_c, v_nz
                  );
                  v_res((i+1)*(XLEN/2)-1 downto i*(XLEN/2)) := v_lres2;
                  v_any := v_any or v_nz;
                  v_all := v_all and v_nz;
                end loop;

              when LANE_4X =>
                for i in 0 to 3 loop
                  eval_lane(
                    XLEN/4,
                    v_eff_a((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                    trig_b_i((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                    v_eff_m((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                    trig_op_i, v_lres4, v_c, v_nz
                  );
                  v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := v_lres4;
                  v_any := v_any or v_nz;
                  v_all := v_all and v_nz;
                end loop;

              when others => -- LANE_8X
                if G_SWAR_NIBBLE_EN then
                  for i in 0 to 7 loop
                    eval_lane(
                      XLEN/8,
                      v_eff_a((i+1)*(XLEN/8)-1 downto i*(XLEN/8)),
                      trig_b_i((i+1)*(XLEN/8)-1 downto i*(XLEN/8)),
                      v_eff_m((i+1)*(XLEN/8)-1 downto i*(XLEN/8)),
                      trig_op_i, v_lres8, v_c, v_nz
                    );
                    v_res((i+1)*(XLEN/8)-1 downto i*(XLEN/8)) := v_lres8;
                    v_any := v_any or v_nz;
                    v_all := v_all and v_nz;
                  end loop;
                else
                  for i in 0 to 3 loop
                    eval_lane(
                      XLEN/4,
                      v_eff_a((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                      trig_b_i((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                      v_eff_m((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                      trig_op_i, v_lres4, v_c, v_nz
                    );
                    v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := v_lres4;
                    v_any := v_any or v_nz;
                    v_all := v_all and v_nz;
                  end loop;
                end if;
            end case;
          else
            case lane_reg is
              when LANE_1X =>
                eval_lane(XLEN, op_a_reg, op_b_reg, op_m_reg, opc_reg, v_lres1, v_c, v_nz);
                v_res := v_lres1;
                v_any := v_nz;
                v_all := v_nz;

              when LANE_2X =>
                for i in 0 to 1 loop
                  eval_lane(
                    XLEN/2,
                    op_a_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2)),
                    op_b_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2)),
                    op_m_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2)),
                    opc_reg, v_lres2, v_c, v_nz
                  );
                  v_res((i+1)*(XLEN/2)-1 downto i*(XLEN/2)) := v_lres2;
                  v_any := v_any or v_nz;
                  v_all := v_all and v_nz;
                end loop;

              when LANE_4X =>
                for i in 0 to 3 loop
                  eval_lane(
                    XLEN/4,
                    op_a_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                    op_b_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                    op_m_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                    opc_reg, v_lres4, v_c, v_nz
                  );
                  v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := v_lres4;
                  v_any := v_any or v_nz;
                  v_all := v_all and v_nz;
                end loop;

              when others => -- LANE_8X
                if G_SWAR_NIBBLE_EN then
                  for i in 0 to 7 loop
                    eval_lane(
                      XLEN/8,
                      op_a_reg((i+1)*(XLEN/8)-1 downto i*(XLEN/8)),
                      op_b_reg((i+1)*(XLEN/8)-1 downto i*(XLEN/8)),
                      op_m_reg((i+1)*(XLEN/8)-1 downto i*(XLEN/8)),
                      opc_reg, v_lres8, v_c, v_nz
                    );
                    v_res((i+1)*(XLEN/8)-1 downto i*(XLEN/8)) := v_lres8;
                    v_any := v_any or v_nz;
                    v_all := v_all and v_nz;
                  end loop;
                else
                  -- Fallback to 4X when SWAR_NIBBLE_EN = false
                  for i in 0 to 3 loop
                    eval_lane(
                      XLEN/4,
                      op_a_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                      op_b_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                      op_m_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4)),
                      opc_reg, v_lres4, v_c, v_nz
                    );
                    v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := v_lres4;
                    v_any := v_any or v_nz;
                    v_all := v_all and v_nz;
                  end loop;
                end if;
            end case;
          end if;

          res_reg   <= v_res;
          f_c_reg   <= v_c;
          f_any_reg <= v_any;
          f_all_reg <= v_all;
          if unsigned(v_res) = 0 then
            f_z_reg <= '1';
          else
            f_z_reg <= '0';
          end if;
        else
          f_we_reg <= '0';
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
