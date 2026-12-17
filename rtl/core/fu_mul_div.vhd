-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Registered Pipelined MUL/MAC/DOT + Non-Trapping DIV/REM
-- 100% Vendor-Independent VHDL-2008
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
begin

  res_o <= res_reg;

  process (clk_i)
    variable v_prod_ss : signed(2*XLEN-1 downto 0);
    variable v_prod_uu : unsigned(2*XLEN-1 downto 0);
    variable v_prod_su : signed(2*XLEN+1 downto 0);
    variable v_dot     : signed(XLEN-1 downto 0);
    variable v_res     : xlen_t;
    constant MIN_S     : signed(XLEN-1 downto 0) := ('1', others => '0');
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        op_a_reg <= (others => '0');
        op_b_reg <= (others => '0');
        opc_reg  <= (others => '0');
        trig_reg <= '0';
        acc_reg  <= (others => '0');
        res_reg  <= (others => '0');
      else
        if a_we_i = '1' then
          op_a_reg <= a_data_i;
        end if;
        trig_reg <= trig_we_i;
        if trig_we_i = '1' then
          op_b_reg <= trig_b_i;
          opc_reg  <= trig_op_i;
        end if;

        if trig_reg = '1' then
          v_res := (others => '0');
          case opc_reg is
            when MUL_OP_MUL =>
              v_prod_ss := signed(op_a_reg) * signed(op_b_reg);
              v_res     := std_logic_vector(v_prod_ss(XLEN-1 downto 0));

            when MUL_OP_MULH =>
              v_prod_ss := signed(op_a_reg) * signed(op_b_reg);
              v_res     := std_logic_vector(v_prod_ss(2*XLEN-1 downto XLEN));

            when MUL_OP_MULHU =>
              v_prod_uu := unsigned(op_a_reg) * unsigned(op_b_reg);
              v_res     := std_logic_vector(v_prod_uu(2*XLEN-1 downto XLEN));

            when MUL_OP_MULHSU =>
              v_prod_su := signed(op_a_reg(XLEN-1) & op_a_reg) * signed('0' & op_b_reg);
              v_res     := std_logic_vector(v_prod_su(2*XLEN-1 downto XLEN));

            when MUL_OP_MAC =>
              v_prod_ss := signed(op_a_reg) * signed(op_b_reg);
              v_res     := std_logic_vector(signed(acc_reg) + v_prod_ss(XLEN-1 downto 0));
              acc_reg   <= v_res;

            when MUL_OP_DOT =>
              v_dot := (others => '0');
              for i in 0 to (XLEN/8)-1 loop
                v_dot := v_dot + resize(
                  signed(op_a_reg((i+1)*8-1 downto i*8)) * signed(op_b_reg((i+1)*8-1 downto i*8)),
                  XLEN
                );
              end loop;
              v_res := std_logic_vector(v_dot);

            when MUL_OP_DIV =>
              if G_DIV_EN then
                if signed(op_b_reg) = 0 then
                  v_res := (others => '1');
                elsif signed(op_a_reg) = MIN_S and signed(op_b_reg) = -1 then
                  v_res := std_logic_vector(MIN_S);
                else
                  v_res := std_logic_vector(signed(op_a_reg) / signed(op_b_reg));
                end if;
              end if;

            when MUL_OP_DIVU =>
              if G_DIV_EN then
                if unsigned(op_b_reg) = 0 then
                  v_res := (others => '1');
                else
                  v_res := std_logic_vector(unsigned(op_a_reg) / unsigned(op_b_reg));
                end if;
              end if;

            when MUL_OP_REM =>
              if G_DIV_EN then
                if signed(op_b_reg) = 0 then
                  v_res := op_a_reg;
                elsif signed(op_a_reg) = MIN_S and signed(op_b_reg) = -1 then
                  v_res := (others => '0');
                else
                  v_res := std_logic_vector(signed(op_a_reg) rem signed(op_b_reg));
                end if;
              end if;

            when MUL_OP_REMU =>
              if G_DIV_EN then
                if unsigned(op_b_reg) = 0 then
                  v_res := op_a_reg;
                else
                  v_res := std_logic_vector(unsigned(op_a_reg) rem unsigned(op_b_reg));
                end if;
              end if;

            when others =>
              v_res := (others => '0');
          end case;
          res_reg <= v_res;
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
