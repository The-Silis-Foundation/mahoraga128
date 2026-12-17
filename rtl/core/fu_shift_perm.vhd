-- SPDX-License-Identifier: Apache-2.0
-- =============================================================================
-- Mahoraga v0 - Registered Shifter, BEXT/BINS, Mask-Driven PEXT & Permute FU
-- 100% Vendor-Independent VHDL-2008
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mahoraga_pkg.all;

entity fu_shift_perm is
  port (
    clk_i     : in  std_logic;
    rst_i     : in  std_logic;
    a_we_i    : in  std_logic;
    a_data_i  : in  xlen_t;
    c_we_i    : in  std_logic;
    c_data_i  : in  xlen_t;
    trig_we_i : in  std_logic;
    trig_op_i : in  std_logic_vector(3 downto 0);
    trig_b_i  : in  xlen_t;
    lane_i    : in  lane_mode_t;
    res_o     : out xlen_t
  );
end entity fu_shift_perm;

architecture rtl of fu_shift_perm is
  signal op_a_reg : xlen_t := (others => '0');
  signal op_b_reg : xlen_t := (others => '0');
  signal op_c_reg : xlen_t := (others => '0');
  signal opc_reg  : std_logic_vector(3 downto 0) := (others => '0');
  signal lane_reg : lane_mode_t := LANE_1X;
  signal trig_reg : std_logic := '0';
  signal res_reg  : xlen_t := (others => '0');
begin

  res_o <= res_reg;

  process (clk_i)
    variable v_res   : xlen_t;
    variable v_shamt : natural;
    variable v_off   : natural;
    variable v_wid   : natural;
    variable v_k     : natural;
    variable v_cnt   : natural;
    variable v_found : boolean;
    variable v_sel   : natural;
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        op_a_reg <= (others => '0');
        op_b_reg <= (others => '0');
        op_c_reg <= (others => '0');
        opc_reg  <= (others => '0');
        lane_reg <= LANE_1X;
        trig_reg <= '0';
        res_reg  <= (others => '0');
      else
        if a_we_i = '1' then
          op_a_reg <= a_data_i;
        end if;
        if c_we_i = '1' then
          op_c_reg <= c_data_i;
        end if;
        trig_reg <= trig_we_i;
        if trig_we_i = '1' then
          op_b_reg <= trig_b_i;
          opc_reg  <= trig_op_i;
          lane_reg <= lane_i;
        end if;

        if trig_reg = '1' then
          v_res   := (others => '0');
          v_shamt := to_integer(unsigned(op_b_reg(5 downto 0))) mod XLEN;

          case opc_reg is
            when SHF_OP_SLL =>
              if lane_reg = LANE_2X then
                v_shamt := to_integer(unsigned(op_b_reg(3 downto 0)));
                for i in 0 to 1 loop
                  v_res((i+1)*(XLEN/2)-1 downto i*(XLEN/2)) := std_logic_vector(
                    shift_left(unsigned(op_a_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2))), v_shamt)
                  );
                end loop;
              elsif lane_reg = LANE_4X then
                v_shamt := to_integer(unsigned(op_b_reg(2 downto 0)));
                for i in 0 to 3 loop
                  v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := std_logic_vector(
                    shift_left(unsigned(op_a_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4))), v_shamt)
                  );
                end loop;
              else
                v_res := std_logic_vector(shift_left(unsigned(op_a_reg), v_shamt));
              end if;

            when SHF_OP_SRL =>
              if lane_reg = LANE_2X then
                v_shamt := to_integer(unsigned(op_b_reg(3 downto 0)));
                for i in 0 to 1 loop
                  v_res((i+1)*(XLEN/2)-1 downto i*(XLEN/2)) := std_logic_vector(
                    shift_right(unsigned(op_a_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2))), v_shamt)
                  );
                end loop;
              elsif lane_reg = LANE_4X then
                v_shamt := to_integer(unsigned(op_b_reg(2 downto 0)));
                for i in 0 to 3 loop
                  v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := std_logic_vector(
                    shift_right(unsigned(op_a_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4))), v_shamt)
                  );
                end loop;
              else
                v_res := std_logic_vector(shift_right(unsigned(op_a_reg), v_shamt));
              end if;

            when SHF_OP_SRA =>
              if lane_reg = LANE_2X then
                v_shamt := to_integer(unsigned(op_b_reg(3 downto 0)));
                for i in 0 to 1 loop
                  v_res((i+1)*(XLEN/2)-1 downto i*(XLEN/2)) := std_logic_vector(
                    shift_right(signed(op_a_reg((i+1)*(XLEN/2)-1 downto i*(XLEN/2))), v_shamt)
                  );
                end loop;
              elsif lane_reg = LANE_4X then
                v_shamt := to_integer(unsigned(op_b_reg(2 downto 0)));
                for i in 0 to 3 loop
                  v_res((i+1)*(XLEN/4)-1 downto i*(XLEN/4)) := std_logic_vector(
                    shift_right(signed(op_a_reg((i+1)*(XLEN/4)-1 downto i*(XLEN/4))), v_shamt)
                  );
                end loop;
              else
                v_res := std_logic_vector(shift_right(signed(op_a_reg), v_shamt));
              end if;

            when SHF_OP_ROL =>
              v_res := std_logic_vector(rotate_left(unsigned(op_a_reg), v_shamt));

            when SHF_OP_ROR =>
              v_res := std_logic_vector(rotate_right(unsigned(op_a_reg), v_shamt));

            when SHF_OP_BEXT =>
              v_off := to_integer(unsigned(op_b_reg(5 downto 0))) mod XLEN;
              v_wid := to_integer(unsigned(op_b_reg(11 downto 6)));
              for i in 0 to XLEN-1 loop
                if i < v_wid and (v_off + i) < XLEN then
                  v_res(i) := op_a_reg(v_off + i);
                end if;
              end loop;

            when SHF_OP_BINS =>
              v_res := op_a_reg;
              v_off := to_integer(unsigned(op_b_reg(5 downto 0))) mod XLEN;
              v_wid := to_integer(unsigned(op_b_reg(11 downto 6)));
              for i in 0 to XLEN-1 loop
                if i < v_wid and (v_off + i) < XLEN then
                  v_res(v_off + i) := op_c_reg(i);
                end if;
              end loop;

            when SHF_OP_PEXT =>
              -- General, mask-driven parallel bit extract (gathers bits where B[i]=1)
              v_k := 0;
              for i in 0 to XLEN-1 loop
                if op_b_reg(i) = '1' then
                  v_res(v_k) := op_a_reg(i);
                  v_k := v_k + 1;
                end if;
              end loop;

            when SHF_OP_BSWAP =>
              for i in 0 to (XLEN/8)-1 loop
                v_res((i+1)*8-1 downto i*8) := op_a_reg((XLEN/8-i)*8-1 downto (XLEN/8-1-i)*8);
              end loop;

            when SHF_OP_SHUFFLE =>
              -- Byte-level permute: byte i of res selects byte B[2*i+1 : 2*i] of A
              for i in 0 to (XLEN/8)-1 loop
                v_sel := to_integer(unsigned(op_b_reg(i*2+1 downto i*2))) mod (XLEN/8);
                v_res((i+1)*8-1 downto i*8) := op_a_reg((v_sel+1)*8-1 downto v_sel*8);
              end loop;

            when SHF_OP_ZIP =>
              -- Interleave low-half bytes of A and B
              for i in 0 to (XLEN/16)-1 loop
                v_res((2*i+1)*8-1 downto (2*i)*8)   := op_a_reg((i+1)*8-1 downto i*8);
                v_res((2*i+2)*8-1 downto (2*i+1)*8) := op_b_reg((i+1)*8-1 downto i*8);
              end loop;

            when SHF_OP_UNZIP =>
              -- Extract even bytes of A (low half) and B (high half)
              for i in 0 to (XLEN/16)-1 loop
                v_res((i+1)*8-1 downto i*8)                  := op_a_reg((2*i+1)*8-1 downto (2*i)*8);
                v_res((i+1+XLEN/16)*8-1 downto (i+XLEN/16)*8) := op_b_reg((2*i+1)*8-1 downto (2*i)*8);
              end loop;

            when SHF_OP_POPCNT =>
              v_cnt := 0;
              for i in 0 to XLEN-1 loop
                if op_a_reg(i) = '1' then
                  v_cnt := v_cnt + 1;
                end if;
              end loop;
              v_res := std_logic_vector(to_unsigned(v_cnt, XLEN));

            when SHF_OP_CLZ =>
              v_cnt   := 0;
              v_found := false;
              for i in XLEN-1 downto 0 loop
                if not v_found then
                  if op_a_reg(i) = '1' then
                    v_found := true;
                  else
                    v_cnt := v_cnt + 1;
                  end if;
                end if;
              end loop;
              v_res := std_logic_vector(to_unsigned(v_cnt, XLEN));

            when SHF_OP_FIRST_MATCH =>
              -- Index of lowest non-zero byte (0..XLEN/8-1), or all-ones if none
              v_res   := (others => '1');
              v_found := false;
              for i in 0 to (XLEN/8)-1 loop
                if not v_found and unsigned(op_a_reg((i+1)*8-1 downto i*8)) /= 0 then
                  v_res   := std_logic_vector(to_unsigned(i, XLEN));
                  v_found := true;
                end if;
              end loop;

            when others =>
              v_res := (others => '0');
          end case;

          res_reg <= v_res;
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
