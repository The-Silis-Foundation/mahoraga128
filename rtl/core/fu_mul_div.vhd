-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Registered Pipelined MUL/MAC/DOT + Iterative Radix-2 DIV/REM
-- 100% Vendor-Independent VHDL-2008 (Zero combinational '/' or 'rem')
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity fu_mul_div is
  generic (
    G_DIV_EN : boolean := FU_DIV_EN
  );
  port (
    clk_i     : in  std_logic;
    rst_i     : in  std_logic;
    a_we_i    : in  std_logic;
    a_data_i  : in  xlen_t;
    trig_we_i : in  std_logic;
    trig_op_i : in  std_logic_vector(3 downto 0);
    trig_b_i  : in  xlen_t;
    res_o     : out xlen_t
  );
end entity fu_mul_div;

architecture rtl of fu_mul_div is
  signal op_a_reg : xlen_t := (others => '0');
  signal op_b_reg : xlen_t := (others => '0');
  signal opc_reg  : std_logic_vector(3 downto 0) := (others => '0');
  signal trig_reg : std_logic := '0';
  signal acc_reg  : xlen_t := (others => '0');
  signal res_reg  : xlen_t := (others => '0');

  -- Iterative radix-2 restoring divider state (XLEN cycles)
  signal div_busy  : std_logic := '0';
  signal div_cnt   : natural range 0 to XLEN := 0;
  signal div_num   : unsigned(XLEN-1 downto 0) := (others => '0');
  signal div_den   : unsigned(XLEN-1 downto 0) := (others => '0');
  signal div_rem   : unsigned(XLEN-1 downto 0) := (others => '0');
  signal div_quo   : unsigned(XLEN-1 downto 0) := (others => '0');
  signal div_q_neg : std_logic := '0';
  signal div_r_neg : std_logic := '0';
  signal div_is_rm : std_logic := '0';
begin

  res_o <= res_reg;

  process (clk_i)
    variable v_prod_ss : signed(2*XLEN-1 downto 0);
    variable v_prod_uu : unsigned(2*XLEN-1 downto 0);
    variable v_prod_su : signed(2*XLEN+1 downto 0);
    variable v_dot     : signed(XLEN-1 downto 0);
    variable v_res     : xlen_t;
    variable v_ua      : unsigned(XLEN-1 downto 0);
    variable v_ub      : unsigned(XLEN-1 downto 0);
    variable v_is_sgn  : boolean;
    variable v_rem_sh  : unsigned(XLEN downto 0);
    variable v_rem_nx  : unsigned(XLEN-1 downto 0);
    variable v_quo_nx  : unsigned(XLEN-1 downto 0);
    constant MIN_S     : signed(XLEN-1 downto 0) := ('1', others => '0');
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        op_a_reg  <= (others => '0');
        op_b_reg  <= (others => '0');
        opc_reg   <= (others => '0');
        trig_reg  <= '0';
        acc_reg   <= (others => '0');
        res_reg   <= (others => '0');
        div_busy  <= '0';
        div_cnt   <= 0;
        div_num   <= (others => '0');
        div_den   <= (others => '0');
        div_rem   <= (others => '0');
        div_quo   <= (others => '0');
        div_q_neg <= '0';
        div_r_neg <= '0';
        div_is_rm <= '0';
      else
        if a_we_i = '1' then
          op_a_reg <= a_data_i;
        end if;
        trig_reg <= trig_we_i;
        if trig_we_i = '1' then
          op_b_reg <= trig_b_i;
          opc_reg  <= trig_op_i;
        end if;

        -- Iterative radix-2 restoring divider step
        if G_DIV_EN and div_busy = '1' then
          v_rem_sh := ('0' & div_rem(XLEN-2 downto 0) & div_num(XLEN-1));
          div_num  <= div_num(XLEN-2 downto 0) & '0';
          if v_rem_sh >= ('0' & div_den) then
            v_rem_nx := resize(v_rem_sh - ('0' & div_den), XLEN);
            v_quo_nx := div_quo(XLEN-2 downto 0) & '1';
          else
            v_rem_nx := v_rem_sh(XLEN-1 downto 0);
            v_quo_nx := div_quo(XLEN-2 downto 0) & '0';
          end if;
          div_rem <= v_rem_nx;
          div_quo <= v_quo_nx;

          if div_cnt = 1 then
            div_busy <= '0';
            div_cnt  <= 0;
            if div_is_rm = '1' then
              if div_r_neg = '1' then
                res_reg <= std_logic_vector(-signed(v_rem_nx));
              else
                res_reg <= std_logic_vector(v_rem_nx);
              end if;
            else
              if div_q_neg = '1' then
                res_reg <= std_logic_vector(-signed(v_quo_nx));
              else
                res_reg <= std_logic_vector(v_quo_nx);
              end if;
            end if;
          else
            div_cnt <= div_cnt - 1;
          end if;
        end if;

        -- Trigger stage
        if trig_reg = '1' then
          v_res := (others => '0');
          case opc_reg is
            when MUL_OP_MUL =>
              v_prod_ss := signed(op_a_reg) * signed(op_b_reg);
              res_reg   <= std_logic_vector(v_prod_ss(XLEN-1 downto 0));

            when MUL_OP_MULH =>
              v_prod_ss := signed(op_a_reg) * signed(op_b_reg);
              res_reg   <= std_logic_vector(v_prod_ss(2*XLEN-1 downto XLEN));

            when MUL_OP_MULHU =>
              v_prod_uu := unsigned(op_a_reg) * unsigned(op_b_reg);
              res_reg   <= std_logic_vector(v_prod_uu(2*XLEN-1 downto XLEN));

            when MUL_OP_MULHSU =>
              v_prod_su := signed(op_a_reg(XLEN-1) & op_a_reg) * signed('0' & op_b_reg);
              res_reg   <= std_logic_vector(v_prod_su(2*XLEN-1 downto XLEN));

            when MUL_OP_MAC =>
              v_prod_ss := signed(op_a_reg) * signed(op_b_reg);
              v_res     := std_logic_vector(signed(acc_reg) + v_prod_ss(XLEN-1 downto 0));
              acc_reg   <= v_res;
              res_reg   <= v_res;

            when MUL_OP_DOT =>
              v_dot := (others => '0');
              for i in 0 to (XLEN/8)-1 loop
                v_dot := v_dot + resize(
                  signed(op_a_reg((i+1)*8-1 downto i*8)) * signed(op_b_reg((i+1)*8-1 downto i*8)),
                  XLEN
                );
              end loop;
              res_reg <= std_logic_vector(v_dot);

            when MUL_OP_DIV | MUL_OP_DIVU | MUL_OP_REM | MUL_OP_REMU =>
              if G_DIV_EN then
                v_is_sgn := (opc_reg = MUL_OP_DIV) or (opc_reg = MUL_OP_REM);
                if unsigned(op_b_reg) = 0 then
                  if opc_reg = MUL_OP_DIV or opc_reg = MUL_OP_DIVU then
                    res_reg <= (others => '1');
                  else
                    res_reg <= op_a_reg;
                  end if;
                elsif v_is_sgn and signed(op_a_reg) = MIN_S and signed(op_b_reg) = -1 then
                  if opc_reg = MUL_OP_DIV then
                    res_reg <= std_logic_vector(MIN_S);
                  else
                    res_reg <= (others => '0');
                  end if;
                else
                  if v_is_sgn and op_a_reg(XLEN-1) = '1' then
                    v_ua := unsigned(-signed(op_a_reg));
                  else
                    v_ua := unsigned(op_a_reg);
                  end if;
                  if v_is_sgn and op_b_reg(XLEN-1) = '1' then
                    v_ub := unsigned(-signed(op_b_reg));
                  else
                    v_ub := unsigned(op_b_reg);
                  end if;
                  div_num   <= v_ua;
                  div_den   <= v_ub;
                  div_rem   <= (others => '0');
                  div_quo   <= (others => '0');
                  div_cnt   <= XLEN;
                  div_busy  <= '1';
                  div_is_rm <= '1' when (opc_reg = MUL_OP_REM or opc_reg = MUL_OP_REMU) else '0';
                  div_q_neg <= '1' when (v_is_sgn and (op_a_reg(XLEN-1) /= op_b_reg(XLEN-1))) else '0';
                  div_r_neg <= '1' when (v_is_sgn and op_a_reg(XLEN-1) = '1') else '0';
                end if;
              else
                res_reg <= (others => '0');
              end if;

            when others =>
              res_reg <= (others => '0');
          end case;
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
